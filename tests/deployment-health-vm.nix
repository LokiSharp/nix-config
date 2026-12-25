{
  name = "deployment-health-ssh";
  # Also run on builders without /dev/kvm.
  requiredFeatures.kvm = false;
  globalTimeout = 300;

  nodes.machine = { config, lib, pkgs, ... }: {
    imports = [ ../modules/nixos/base/health ../modules/nixos/base/ssh.nix ];
    _module.args.mylib = {
      relativeToRoot = lib.path.append ../.;
      withConfig = _: { this = { sshPort = 22; networks.dn42.anycastDns = false; }; };
    };
    _module.args.myvars = {
      healthcheckUsername = "healthcheck";
      healthcheck.authorizedKeys = [ ];
    };

    virtualisation.memorySize = 1536;
    systemd.services.health-fixture = {
      wantedBy = [ "multi-user.target" ];
      serviceConfig.ExecStart = "${pkgs.busybox}/bin/busybox httpd -f -p 127.0.0.1:8890 -h ${pkgs.writeTextDir "health" "ok"}";
    };
    deployment.healthChecks.httpProbes.fixture = "http://127.0.0.1:8890/health";
    security.sudo.enable = true;
    services.postgresql.enable = true;
    deployment.healthChecks.requiredUnits = [ "postgresql" "health-fixture" ];
    environment.etc."test-units".text = lib.concatMapStringsSep " " (unit: "${unit}.service")
      (lib.sort builtins.lessThan config.deployment.healthChecks.requiredUnits);
  };

  testScript = ''
    import shlex

    machine.start()
    for unit in ["sshd.service", "postgresql.service", "health-fixture.service", "multi-user.target"]:
        machine.wait_for_unit(unit)

    # Separate identities are generated in this guest and never enter the store.
    machine.succeed("mkdir -p /etc/ssh/authorized_keys.d")
    for key in ["admin", "probe", "unapproved"]:
        machine.succeed(f'ssh-keygen -q -t ed25519 -f /run/{key} -N ""')
    machine.succeed(
        "install -m 644 /run/admin.pub /etc/ssh/authorized_keys.d/root",
        "sed 's/^/restrict /' /run/probe.pub > /etc/ssh/authorized_keys.d/healthcheck",
        "sed 's/^/127.0.0.1 /' /etc/ssh/ssh_host_ed25519_key.pub > /run/known_hosts",
        "install -d -o healthcheck -g healthcheck -m 700 /var/lib/healthcheck/.ssh",
        "install -o healthcheck -g healthcheck -m 600 /run/unapproved.pub /var/lib/healthcheck/.ssh/authorized_keys",
        "echo 'touch /tmp/rc-ran' > /var/lib/healthcheck/.ssh/rc",
    )

    options = (
        "-F /dev/null -o UserKnownHostsFile=/run/known_hosts -o StrictHostKeyChecking=yes "
        "-o IdentitiesOnly=yes -o BatchMode=yes -o ConnectTimeout=12 -o HostKeyAlgorithms=ssh-ed25519 "
    )
    ssh = "timeout 24 ssh -n -T " + options
    admin = ssh + "-i /run/admin root@127.0.0.1 "
    probe = ssh + "-i /run/probe "
    health = probe + "healthcheck@127.0.0.1 "

    with subtest("only system keys authenticate, and the probe cannot log in as root"):
        machine.succeed(admin + "'id -u' | grep -x 0")
        for client in [ssh + "-i /run/unapproved healthcheck@", probe + "root@"]:
            code, output = machine.execute(client + "127.0.0.1 hostname 2>&1")
            assert code == 255 and "Permission denied" in output, (code, output)
        machine.succeed(health + "hostname | grep -x machine", "test ! -e /tmp/rc-ran")

    with subtest("declared health checks and redacted journal"):
        units = machine.succeed("cat /etc/test-units").strip()
        states = machine.succeed(health + shlex.quote("systemctl is-active " + units)).splitlines()
        assert states == ["active"] * len(units.split()), (units, states)
        machine.succeed(
            health + "'systemctl --failed --no-legend --no-pager'",
            health + "'systemctl is-system-running' | grep -x running",
            health + "'readlink -f /run/current-system/kernel'",
        )
        curl = "curl --fail --silent --show-error --max-time 8 http://127.0.0.1:8890/"
        assert machine.succeed(health + shlex.quote(curl + "health")).strip() == ""
        helper = machine.succeed(health + "'readlink -f /run/current-system/sw/bin/deployment-health-root'").strip()
        assert helper.startswith("/nix/store/") and helper.endswith("/bin/deployment-health-root")
        sudo = "sudo -n " + helper + " "
        assert machine.succeed(health + shlex.quote(sudo + "postgresql 15")).strip() == "1"
        machine.succeed("logger -p user.err sensitive-test-message && journalctl --sync")
        for minutes in ["1", "1440"]:
            result = machine.succeed(health + shlex.quote(sudo + "journal " + minutes) + " 2>&1")
            assert "Unexpected high-priority logs" in result and "sensitive-test-message" not in result, result

    with subtest("reject shell, arbitrary services, file transfer and forwarding"):
        for request in [
            "", "id", "sh", "hostname; id", "systemctl is-active unlisted.service",
            curl + "private", sudo + "journal 1441", sudo + "bird-protocols 1",
        ]:
            code, output = machine.execute(health + shlex.quote(request) + " 2>&1")
            assert code == 126 and "Only configured deployment health checks" in output, (request, code, output)
        code, output = machine.execute(probe + "-s healthcheck@127.0.0.1 sftp 2>&1")
        assert code == 126, (code, output)
        machine.succeed("echo pwd > /run/sftp-test")
        code, output = machine.execute(
            "timeout 24 sftp " + options + "-i /run/probe -b /run/sftp-test healthcheck@127.0.0.1 2>&1"
        )
        assert code == 255 and "Remote working directory" not in output, (code, output)
        code, output = machine.execute(
            probe + "-N -o ExitOnForwardFailure=yes -R 127.0.0.1:45678:127.0.0.1:8890 healthcheck@127.0.0.1 2>&1"
        )
        assert code == 255 and "forwarding failed" in output, (code, output)
        machine.succeed(admin + "'id -u' | grep -x 0")
  '';
}

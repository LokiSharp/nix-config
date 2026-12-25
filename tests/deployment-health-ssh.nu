source ../utils.nu

def assert [condition: bool, message: string] {
    if not $condition { error make {msg: $message} }
}

def ssh-settings [host: record, user: string] {
    ^sshd -G -T -C $"user=($user),addr=127.0.0.1,host=localhost" -f $host.sshdConfig
    | lines | each { str lowercase }
}

def request [shell: string, command: string] {
    with-env { SSH_ORIGINAL_COMMAND: $command } { ^$shell -c $shell | complete }
}

assert ((since-to-minutes "-1 minute") == 1) "minimum health window rejected"
assert ((since-to-minutes "-24 hours") == 1440) "maximum health window rejected"
for window in ["-0 minutes" "-25 hours" "-1441 minutes"] {
    let rejected = (try { since-to-minutes $window | ignore; false } catch { true })
    assert $rejected $"invalid health window accepted: ($window)"
}
let excluded = "-- No entries --\nIgnoring duplicate name\nkex_exchange_identification reset [preauth]\n"
assert (($excluded | unexpected-journal-lines) | is-empty) "known journal exceptions changed"
assert ((($excluded + "service error") | unexpected-journal-lines) == ["service error"]) "journal error ignored"

for host in (open $env.TEST_HOSTS | values) {
    let shell = $host.shell
    let settings = (ssh-settings $host $host.healthUser)
    for line in [
        $"forcecommand ($shell)"
        "authorizedkeysfile /etc/ssh/authorized_keys.d/%u"
        "authorizedkeyscommand none"
        "authenticationmethods publickey"
        "disableforwarding yes"
        "permittty no"
        "permittunnel no"
        "permituserenvironment no"
        "permituserrc no"
        "x11forwarding no"
    ] {
        assert ($line in $settings) $"($host.name) missing ($line)"
    }
    let keys = (open --raw $host.authorizedKeys | lines | where {|key| ($key | str trim) != "" })
    assert (not ($keys | is-empty)) $"($host.name) missing system key file"
    assert ($keys | all {|key| $key | str starts-with "restrict ssh-ed25519 " }) "Unrestricted health key"
    for admin in [root $host.adminUser] {
        let other = (ssh-settings $host $admin)
        assert ("forcecommand none" in $other) $"($admin) inherited healthcheck restrictions"
        assert ("permittty yes" in $other) $"($admin) lost its terminal"
    }

    # Run the installed executable directly for negative cases. No mock SSH
    # transport, shell parsing or privileged programs should be reached.
    let helper = ((request $shell "readlink -f /run/current-system/sw/bin/deployment-health-root").stdout | str trim)
    assert ($helper | str ends-with "/bin/deployment-health-root") "Missing privileged helper"
    assert ((request $shell "hostname").exit_code == 0) "Hostname check failed"
    assert ((^$shell | complete).exit_code == 126) "Interactive login was not refused"
    assert ((^$shell -c hostname | complete).exit_code == 126) "Direct shell invocation was accepted"
    if "postgresql" not-in $host.requiredUnits {
        assert ((request $shell $"sudo -n ($helper) postgresql 15").exit_code == 126) "Undeclared database check allowed"
    }
    if not $host.networks.dn42.anycastDns {
        assert ((request $shell "dig +time=5 +tries=1 +short @127.0.0.1 slk.dn42 SOA").exit_code == 126) "Undeclared DNS check allowed"
    }
    for command in [
        "" "sh" "id" "internal-sftp" "scp -t /tmp" "hostname; id" "hostname\nid"
        "readlink -f /etc/passwd" "systemctl is-active sshd.service"
        "curl --fail --silent --show-error --max-time 8 http://127.0.0.1:9090/api/v1/query"
        "curl --fail --silent --show-error --max-time 8 http://192.0.2.1/"
        "sudo -n /tmp/deployment-health-root journal 15"
        $"sudo -n ($helper) unknown 15"
        $"sudo -n ($helper) journal 0"
        $"sudo -n ($helper) journal 015"
        $"sudo -n ($helper) journal 1441"
        $"sudo -n ($helper) journal 999999999999999999999"
        $"sudo -n ($helper) journal 15 extra"
        $"sudo -n ($helper) journal 15; id"
    ] {
        assert ((request $shell $command).exit_code == 126) $"($host.name) accepted ($command)"
    }

    # Reuse the actual deployment client for all positive requests. The mock
    # only substitutes the SSH transport and the machine-local services.
    let protocols = $host.requiredBirdProtocols | each {|name|
        if ($name | str starts-with "ibgp_loki_net_") {
            $"($name) BGP master up now Established"
        } else { $"($name) OSPF master up now Running" }
    } | str join (char nl)
    with-env {TEST_SHELL: $shell, TEST_HOSTNAME: $host.name, TEST_PROTOCOLS: $protocols} {
        let boot = (ssh-command $host $boot_probe)
        assert ($boot.exit_code == 0 and ($boot.stdout | str ends-with '[{},{}]')) "Boot preview failed"
        assert ((check-deployment-host $host 15) == 0) $"($host.name) health check failed"
    }
}

inputs@{ self
, nixpkgs
, ...
}:
let
  inherit (inputs.nixpkgs) lib;
  mylib = import ../lib { inherit lib; };
  myvars = import ../vars { inherit lib; };

  genSpecialArgs =
    system:
    inputs
    // {
      inherit mylib myvars;

      # use unstable branch for some packages to get the latest updates
      pkgs-unstable = import inputs.nixpkgs-unstable {
        localSystem = system;
        config.allowUnfree = true;
      };
      pkgs-stable = import inputs.nixpkgs-stable {
        localSystem = system;
        config.allowUnfree = true;
      };
    };

  args = {
    inherit
      inputs
      lib
      mylib
      myvars
      genSpecialArgs
      ;
  };
  nixosSystems = {
    x86_64-linux = import ./x86_64-linux (args // { system = "x86_64-linux"; });
  };

  darwinSystems = {
    aarch64-darwin = import ./aarch64-darwin (args // { system = "aarch64-darwin"; });
  };

  allSystems = nixosSystems // darwinSystems;
  allSystemNames = builtins.attrNames allSystems;
  nixosSystemValues = builtins.attrValues nixosSystems;
  darwinSystemValues = builtins.attrValues darwinSystems;
  allSystemValues = nixosSystemValues ++ darwinSystemValues;
  nixosConfigurations = lib.attrsets.mergeAttrsList (
    map (it: it.nixosConfigurations or { }) nixosSystemValues
  );
  darwinConfigurations = lib.attrsets.mergeAttrsList (
    map (it: it.darwinConfigurations or { }) darwinSystemValues
  );
  colmena = {
    meta =
      (
        let
          system = "x86_64-linux";
        in
        {
          # colmena's default nixpkgs & specialArgs
          nixpkgs = import nixpkgs {
            localSystem = system;
            config.allowUnfree = true;
          };
          specialArgs = genSpecialArgs system;
        }
      )
      // {
        # Require every NixOS system output to explicitly opt in before
        # allowing an unfiltered apply.
        allowApplyAll = lib.all
          (
            it: it.colmenaMeta.allowApplyAll or false
          )
          nixosSystemValues;

        # per-node nixpkgs & specialArgs
        nodeNixpkgs = lib.attrsets.mergeAttrsList (
          map (it: it.colmenaMeta.nodeNixpkgs or { }) nixosSystemValues
        );
        nodeSpecialArgs = lib.attrsets.mergeAttrsList (
          map (it: it.colmenaMeta.nodeSpecialArgs or { }) nixosSystemValues
        );
      };
  }
  // lib.attrsets.mergeAttrsList (map (it: it.colmena or { }) nixosSystemValues);

  # Helper function to generate a set of attributes for each system
  forAllSystems = func: (nixpkgs.lib.genAttrs allSystemNames func);
  formatTestReport =
    system: tests:
    lib.concatStringsSep "\n" (
      map
        (
          name:
          let
            result = tests.${name};
          in
          "[${result.status}] ${system}/${name}"
        )
        (lib.lists.sort builtins.lessThan (builtins.attrNames tests))
    );
  evalTestFailures = lib.mapAttrs
    (
      _system: tests: lib.filterAttrs (_name: result: result.status != "PASS") tests
    )
    (lib.mapAttrs (_system: it: it.evalTestReport or { }) allSystems);
  configuredSecrets =
    (lib.mapAttrs' (name: value: lib.nameValuePair "nixos/${name}" value) nixosConfigurations)
    // (lib.mapAttrs' (name: value: lib.nameValuePair "darwin/${name}" value) darwinConfigurations);
  secretDeclarations = lib.concatMap
    (
      host:
      lib.mapAttrsToList
        (
          name: secret:
            {
              inherit host name;
              file = toString secret.sopsFile;
              key = secret.key or name;
            }
        )
        configuredSecrets.${host}.config.sops.secrets
    )
    (builtins.attrNames configuredSecrets);
  formatTestFailures =
    system: tests:
    lib.concatStringsSep "\n" (
      map (name: "[FAIL] ${system}/${name}") (lib.lists.sort builtins.lessThan (builtins.attrNames tests))
    );

  # Keep formatting and static analysis aligned with the complete flake source.
  qualityCheckSources = [ (lib.escapeShellArg "${self}") ];
in
{
  # Add attribute sets into outputs, for debugging
  debugAttrs = {
    inherit
      nixosSystems
      darwinSystems
      allSystems
      allSystemNames
      ;
  };

  # NixOS Hosts
  inherit nixosConfigurations;

  # Colmena - remote deployment via SSH
  inherit colmena;
  colmenaHive = inputs.colmena.lib.makeHive colmena;

  # macOS Hosts
  inherit darwinConfigurations;

  # Packages
  packages = forAllSystems (system: allSystems.${system}.packages or { });

  formatter = forAllSystems (system: nixpkgs.legacyPackages.${system}.nixpkgs-fmt);

  publicNixosHosts =
    let
      publicHostNames = lib.filter
        (
          name:
          let
            host = mylib.hosts.${lib.toLower name};
          in
          host.public.IPv4 != ""
        )
        (builtins.attrNames nixosConfigurations);
      sortedUnique = values: lib.lists.sort builtins.lessThan (lib.lists.unique values);
    in
    lib.genAttrs publicHostNames (
      name:
      let
        host = mylib.hosts.${lib.toLower name};
        config = nixosConfigurations.${name}.config;
      in
      {
        ipv4 = host.public.IPv4;
        expectedOpenTcpPorts = sortedUnique (
          config.services.openssh.ports ++ config.networking.firewall.allowedTCPPorts
        );
      }
    );

  # Machine-readable data for the Nushell deployment and health-check helpers.
  # SSH targets remain owned by Colmena and are merged into this data at runtime.
  deploymentHostMetadata =
    lib.genAttrs (builtins.attrNames nixosConfigurations) (
      name:
      let
        host = mylib.hosts.${lib.toLower name};
        config = nixosConfigurations.${name}.config;
      in
      {
        inherit name;
        inherit (host) role kind deploymentTags sshPort;
        healthUser = myvars.healthcheckUsername;
        requiredUnits = lib.lists.sort builtins.lessThan config.deployment.healthChecks.requiredUnits;
        inherit (config.deployment.healthChecks) requiredBirdProtocols httpProbes;
        features = {
          diskHealth = host.features.diskHealth.enable;
          firewall = host.features.firewall.enable;
          tailscale = host.features.tailscale.enable;
          zerotier = host.features.zerotier.enable;
        };
        networks = {
          inherit (host.networks) tailscale;
          slk-net = {
            ipv4 = if host.features.zerotier.nodeId != null then host.networks.slk-net.IPv4 else "";
            ipv6 = if host.features.zerotier.nodeId != null then host.networks.slk-net.IPv6 else "";
          };
          dn42 = {
            inherit (host.networks.dn42) enable anycastDns;
            ipv4 = host.networks.dn42.IPv4;
            ipv6 = if host.networks.dn42.enable then host.networks.dn42.IPv6 else "";
          };
          loki-net = {
            inherit (host.networks.loki-net) enable role;
            ipv6 = if host.networks.loki-net.enable then host.networks.loki-net.IPv6 else "";
          };
        };
      }
    );

  # Eval Tests for all NixOS & darwin systems.
  evalTests = lib.lists.all (it: it.evalTests == { }) allSystemValues;
  evalTestResults = lib.mapAttrs (_system: it: it.evalTestResults or { }) allSystems;
  evalTestReport = lib.mapAttrs (_system: it: it.evalTestReport or { }) allSystems;
  inherit evalTestFailures;
  evalTestReportText =
    (lib.concatStringsSep "\n" (
      map (system: formatTestReport system allSystems.${system}.evalTestReport) (
        lib.lists.sort builtins.lessThan allSystemNames
      )
    ))
    + "\n";
  evalTestFailureText =
    let
      text = lib.concatStringsSep "\n" (
        lib.filter (line: line != "") (
          map (system: formatTestFailures system evalTestFailures.${system}) (
            lib.lists.sort builtins.lessThan allSystemNames
          )
        )
      );
    in
    lib.optionalString (text != "") (text + "\n");

  devShells = forAllSystems (
    system:
    let
      pkgs = nixpkgs.legacyPackages.${system};
    in
    {
      default = pkgs.mkShell {
        packages = [
          pkgs.colmena
          pkgs.deadnix
          pkgs.just
          pkgs.nix-output-monitor
          pkgs.nixpkgs-fmt
          pkgs.nushell
          pkgs.statix
        ];
      };
    }
  );

  checks = forAllSystems (
    system:
    let
      pkgs = nixpkgs.legacyPackages.${system};
    in
    {
      # eval-tests per system wrapped in a dummy derivation
      eval-tests =
        let
          res = allSystems.${system}.evalTests == { };
        in
        pkgs.runCommand "eval-tests" { } ''
          if [ "${builtins.toString res}" != "1" ]; then
            echo "Evaluation tests failed!"
            exit 1
          fi
          touch $out
        '';

      format = pkgs.runCommand "nix-format-check"
        {
          nativeBuildInputs = [ pkgs.nixpkgs-fmt ];
        } ''
        for path in ${lib.concatStringsSep " " qualityCheckSources}; do
          nixpkgs-fmt --check "$path"
        done
        touch $out
      '';

      statix = pkgs.runCommand "statix-check"
        {
          nativeBuildInputs = [ pkgs.statix ];
        } ''
        for path in ${lib.concatStringsSep " " qualityCheckSources}; do
          statix check "$path"
        done
        touch $out
      '';

      deadnix = pkgs.runCommand "deadnix-check"
        {
          nativeBuildInputs = [ pkgs.deadnix ];
        } ''
        deadnix --fail ${lib.concatStringsSep " " qualityCheckSources}
        touch $out
      '';
    }
    // lib.optionalAttrs (system == "x86_64-linux") {
      secrets-schema =
        let
          declarations = pkgs.writeText "secret-declarations.json" (builtins.toJSON secretDeclarations);
        in
        pkgs.runCommand "secrets-schema"
          {
            nativeBuildInputs = [
              pkgs.jq
              pkgs.yq-go
            ];
          } ''
          bash ${../tests/secret-recipients.sh} ${inputs.mysecrets} ${../ci/mysecrets} ${declarations}
          while IFS=$'\t' read -r host name file key; do
            if ! SECRET_KEY="$key" yq --exit-status 'has(strenv(SECRET_KEY))' "$file" >/dev/null; then
              echo "$host: secret '$name' expects missing key '$key' in $file" >&2
              exit 1
            fi
          done < <(jq --raw-output '.[] | [.host, .name, .file, .key] | @tsv' ${declarations})
          touch $out
        '';

      secrets-manifests =
        pkgs.linkFarm "secrets-manifests" (
          lib.concatMap
            (
              name:
              let
                build = nixosConfigurations.${name}.config.system.build;
              in
              [
                {
                  name = "${name}-system";
                  path = build."sops-nix-manifest";
                }
                {
                  name = "${name}-users";
                  path = build."sops-nix-users-manifest";
                }
              ]
            )
            (builtins.attrNames nixosConfigurations)
        );

      monitoring-rules = pkgs.runCommand "monitoring-rules"
        {
          nativeBuildInputs = [ pkgs.prometheus.cli ];
        } ''
        promtool check rules ${self}/hosts/server-nixos/services/monitoring/alert_rules/*.yml
        touch $out
      '';

      monitoring-ingress =
        let
          server = nixosConfigurations.Server-NixOS;
          caddy = server.config.services.caddy;
          # Exercise both states even when the locked secrets input predates
          # monitoring auth. Neither test reads a production credential.
          # Read fixtures in the source tree. Interpolating a Nix path would
          # require a separate store copy during read-only flake checks.
          testConfig = fixture: (server.extendModules {
            specialArgs.mysecrets = toString fixture;
          }).config.services.caddy.configFile;
        in
        pkgs.runCommand "monitoring-ingress"
          {
            nativeBuildInputs = [
              caddy.package
              pkgs.curl
              pkgs.openssl
              pkgs.shellcheck
            ];
          } ''
          shellcheck ${../tests/monitoring-ingress.sh}
          bash ${../tests/monitoring-ingress.sh} ${testConfig ../ci/mysecrets} auth
          bash ${../tests/monitoring-ingress.sh} ${testConfig ../ci} deny
          touch $out
        '';

      public-network-accounting =
        let
          collector = nixosConfigurations.Test-NixOS.config.systemd.services.public-network-accounting.serviceConfig.ExecStart;
          rules = ../modules/nixos/base/monitoring/public-network-rules.sh;
          proof = ../modules/nixos/base/monitoring/public-network-rule-proof.sh;
        in
        pkgs.runCommand "public-network-accounting"
          {
            nativeBuildInputs = [
              pkgs.bash
              pkgs.shellcheck
            ];
          } ''
          cp ${rules} public-network-rules.sh
          cp ${proof} public-network-rule-proof.sh
          shellcheck -x public-network-rule-proof.sh
          bash public-network-rule-proof.sh
          test -x ${collector}
          touch $out
        '';

      loki-net-ibgp-export =
        let
          config = nixosConfigurations.MoeDove-TPE.config.services.bird.config;
          rendered = pkgs.writeText "bird.conf" config;
        in
        pkgs.runCommand "loki-net-ibgp-export"
          { nativeBuildInputs = [ pkgs.bird3 ]; }
          ''
            bash ${self}/tests/loki-net-ibgp-export.sh ${rendered}
            touch $out
          '';

      zerotier-controller-members = pkgs.runCommand "zerotier-controller-members"
        { nativeBuildInputs = [ pkgs.jq pkgs.shellcheck ]; }
        ''
          shellcheck -s bash ${../tests/zerotier-controller-members.sh}
          bash ${../tests/zerotier-controller-members.sh} ${../modules/nixos/server/zerotierone-controller/check-members.sh}
          touch $out
        '';

      deployment-rollout = pkgs.runCommand "deployment-rollout"
        {
          nativeBuildInputs = [ pkgs.nushell ];
        } ''
        if ! nu ${self}/tests/deployment-rollout.nu 2>rollout-test.log; then
          cat rollout-test.log >&2
          exit 1
        fi
        touch $out
      '';

      deployment-ssh-identities =
        let
          vm = nixosConfigurations.VM-NixOS.config.home-manager.users.${myvars.username};
          targets = lib.mapAttrsToList
            (name: _:
              let
                inherit ((colmena.${name} { inherit name; }).deployment) targetHost targetPort;
              in
              lib.escapeShellArgs [ name targetHost (toString targetPort) ]
            )
            nixosConfigurations;
        in
        pkgs.runCommand "deployment-ssh-identities"
          { nativeBuildInputs = [ pkgs.openssh ]; }
          ''
            client=${vm.home.file.".ssh/config".source}
            bootstrap=${../nixos-bootstrap/ssh_config}
            source ${../tests/deployment-ssh-identities.sh}
            ${lib.concatMapStringsSep "\n" (args: "check_target ${args}") targets}
            touch $out
          '';

      deployment-ssh-resilience = pkgs.runCommand "deployment-ssh-resilience"
        {
          nativeBuildInputs = [ pkgs.nushell ];
        } ''
        nu ${self}/tests/deployment-ssh-resilience.nu
        touch $out
      '';

      test-lan-isolation = pkgs.testers.runNixOSTest (import ../tests/test-lan-isolation.nix {
        testConfig = nixosConfigurations.Test-NixOS.config;
      });

      network-boundaries = pkgs.testers.runNixOSTest (import ../tests/network-boundaries.nix {
        router = nixosConfigurations.Vultr-JP.config;
        server = nixosConfigurations.Server-NixOS.config;
        # A separate VPS acts as the client for both destinations.
        inherit (mylib.hosts.racknerd-us-ny.networks) tailscale slk-net;
      });

      proxy-egress = pkgs.testers.runNixOSTest (import ../tests/proxy-egress.nix {
        proxyConfig = nixosConfigurations.RackNerd-US-SJ.config;
      });

      deployment-health-vm = pkgs.testers.runNixOSTest (import ../tests/deployment-health-vm.nix);

      deployment-health-ssh =
        let
          inventory = lib.mapAttrs
            (name: systemConfig:
              let
                inherit (systemConfig) config;
              in
              self.deploymentHostMetadata.${name} // {
                adminUser = myvars.username;
                shell = config.users.users.${myvars.healthcheckUsername}.shell;
                sshdConfig = config.environment.etc."ssh/sshd_config".source;
                authorizedKeys = config.environment.etc."ssh/authorized_keys.d/${myvars.healthcheckUsername}".source;
                targetHost = name;
                targetPort = self.deploymentHostMetadata.${name}.sshPort;
              })
            nixosConfigurations;
          mockSsh = pkgs.writeShellScriptBin "ssh" (builtins.readFile ../tests/healthcheck-ssh-mock.sh);
        in
        pkgs.runCommand "deployment-health-ssh"
          {
            nativeBuildInputs = [ mockSsh pkgs.nushell pkgs.openssh pkgs.shellcheck ];
            TEST_HOSTS = pkgs.writeText "healthcheck-hosts.json" (builtins.toJSON inventory);
          } ''
          test "$(command -v ssh)" = ${mockSsh}/bin/ssh
          shellcheck -s bash ${../tests/healthcheck-ssh-mock.sh}
          nu ${self}/tests/deployment-health-ssh.nu
          touch $out
        '';
    }
  );
}

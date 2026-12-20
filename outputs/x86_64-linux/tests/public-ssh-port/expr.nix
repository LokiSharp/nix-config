{ lib
, inputs
, mylib
, outputs
, ...
}:
let
  publicHostNames =
    lib.filter
      (
        name:
        let
          host = mylib.hosts.${lib.toLower name};
        in
        host.public.IPv4 != ""
      )
      (builtins.attrNames outputs.nixosConfigurations);
in
lib.genAttrs publicHostNames (
  name:
  let
    host = mylib.hosts.${lib.toLower name};
    config = outputs.nixosConfigurations.${name}.config;
    nftRuleset = config.networking.nftables.tables.filter.content;
    sshPort = builtins.toString host.sshPort;
    afterInputChain = builtins.elemAt (lib.splitString "chain input {" nftRuleset) 1;
    inputChain = builtins.elemAt (lib.splitString "# Allow all outgoing connections." afterInputChain) 0;
    allowedPorts = lib.concatStringsSep ", " (map toString config.networking.firewall.allowedTCPPorts);
    tcpRule = "tcp dport { ${allowedPorts} } accept";
    tcpRuleParts = lib.splitString tcpRule inputChain;
    colmenaConfig = outputs.colmena.${name} { inherit name; };
    healthMetadata = inputs.self.deploymentHostMetadata.${name};
  in
  {
    sshServiceEnabled = config.services.openssh.enable;
    firewallFeatureEnabled = host.features.firewall.enable;
    opensshListensOnConfiguredPort = config.services.openssh.ports == [ host.sshPort ];
    deploymentTargetPortMatches = colmenaConfig.deployment.targetPort == host.sshPort;
    healthMetadataPortMatches = healthMetadata.sshPort == host.sshPort;
    nftablesEnabled = config.networking.nftables.enable;
    firewallAllowsConfiguredSshPort =
      builtins.elem host.sshPort config.networking.firewall.allowedTCPPorts
      && lib.hasInfix tcpRule inputChain;
    firewallRuleUnique =
      !(lib.hasInfix "tcp dport ${sshPort} accept" inputChain)
      && lib.length (lib.filter (port: port == host.sshPort) config.networking.firewall.allowedTCPPorts) == 1;
    firewallRuleBeforeFinalDrop =
      lib.length tcpRuleParts == 2
      && lib.hasInfix "counter drop" (builtins.elemAt tcpRuleParts 1);
  }
)

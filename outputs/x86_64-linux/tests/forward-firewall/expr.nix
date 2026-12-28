{ lib
, mylib
, outputs
, ...
}:

lib.mapAttrs
  (
    name: system:
    let
      host = mylib.hosts.${lib.toLower name};
      inherit (system) config;
      ruleset = config.networking.nftables.tables.filter.content;
      hasRule = rule: lib.hasInfix rule ruleset;
      takeUntilChainEnd =
        lines:
        if lines == [ ] || lib.trim (lib.head lines) == "}" then
          [ ]
        else
          [ (lib.head lines) ] ++ takeUntilChainEnd (lib.tail lines);
      chainLines = chain:
        let
          sections = lib.splitString "chain ${chain} {" ruleset;
        in
        lib.optionals (lib.length sections == 2)
          (lib.filter (line: line != "" && !lib.hasPrefix "#" line)
            (map lib.trim (takeUntilChainEnd (lib.splitString "\n" (lib.last sections)))));
      inputLines = chainLines "input";
      forwardLines = chainLines "forward";
      beforeState = lines: lib.take (lib.lists.findFirstIndex (lib.hasPrefix "ct state {") 0 lines) lines;
      earlyInput = beforeState inputLines;
      earlyForward = beforeState forwardLines;
      dn42Peers = config.services.dn42 or { };
    in
    {
      dropsInvalidTraffic = hasRule "ct state invalid drop";
      allowsEstablishedTraffic = hasRule "ct state { established, related } accept";
      terminalDefaultDrop = forwardLines != [ ] && lib.last forwardLines == "counter drop";
      noUnconditionalAccept = !(builtins.elem "accept" forwardLines);
      localOnlyBeforeAccept =
        let
          interfaces = config.networking.nftables.localOnlyInterfaces;
          firstAccept = lib.lists.findFirstIndex (lib.hasInfix "accept") 0 forwardLines;
          guards = lib.take firstAccept forwardLines;
        in
        if name == "Test-NixOS" then
          interfaces == [ "ens18" ]
          && builtins.elem ''iifname "ens18" counter drop'' guards
          && builtins.elem ''oifname "ens18" counter drop'' guards
        else
          interfaces == [ ];
      localRoutesNotExported = name != "Test-NixOS" || lib.all
        (family:
          let
            parts = lib.splitString "filter slk_export_filter_${family} {" config.services.bird.config;
          in
          lib.length parts == 2
            && lib.hasPrefix ''if ifname = "ens18" then reject;'' (lib.trim (lib.last parts)))
        [ "v4" "v6" ];
      noBlanketZerotierAccess =
        !(builtins.elem ''iifname "zt-slk0" accept'' inputLines)
        && !(builtins.elem ''oifname "zt-slk0" accept'' inputLines);
      managementSshIsolation =
        let
          homes = [ "Server-NixOS" "Test-NixOS" "VM-NixOS" ];
          homePeers = map (n: mylib.hosts.${lib.toLower n}.networks.slk-net) (lib.remove name homes);
          otherHosts = builtins.removeAttrs mylib.hosts [ (lib.toLower name) ];
          vpsPeers = map (node: node.networks.tailscale)
            (lib.filter (node: node.kind == "vps" && node.features.tailscale.enable) (lib.attrValues otherHosts));
          port = "tcp dport ${toString host.sshPort} ct state new";
          rules = lib.filter (lib.hasInfix port) inputLines;
          covers = prefix: peers: family:
            let values = lib.concatMapStringsSep ", " (peer: peer.${family}) peers;
            in builtins.elem "${prefix} { ${values} } counter drop" earlyInput;
        in
        if builtins.elem name homes || host.kind == "vps" then
          lib.length rules == 4
          && covers ''iifname "zt-slk0" ${port} ip saddr !='' homePeers "IPv4"
          && covers ''iifname "zt-slk0" ${port} ip6 saddr !='' homePeers "IPv6"
          && covers ''iifname "tailscale0" ${port} ip saddr'' vpsPeers "IPv4"
          && covers ''iifname "tailscale0" ${port} ip6 saddr'' vpsPeers "IPv6"
        else rules == [ ];
      ibgpIngressMatchesPeers =
        let
          protocols = config.deployment.healthChecks.requiredBirdProtocols;
          expected = lib.concatMap
            (peerName:
              let
                peer = mylib.hosts.${peerName};
                protocol = "ibgp_loki_net_${lib.replaceStrings [ "-" ] [ "_" ] peerName}_v6";
              in
              lib.optional (builtins.elem protocol protocols)
                ''iifname "zt-slk0" ip6 saddr ${peer.networks.slk-net.IPv6} ip6 daddr ${host.networks.slk-net.IPv6} tcp dport 179 accept'')
            (builtins.attrNames mylib.hosts);
          actual = lib.filter (line: lib.hasInfix "zt-slk0" line && lib.hasInfix "tcp dport 179" line) inputLines;
        in
        lib.sort builtins.lessThan actual == lib.sort builtins.lessThan expected
        && !(builtins.elem 179 config.networking.firewall.allowedTCPPorts);
      slkOspfAllowed =
        if config.services.bird.enable or false then
          hasRule ''iifname "zt-slk0" meta l4proto 89 accept''
        else
          !(hasRule ''meta l4proto 89 accept'');
      slkRoutedForward =
        if config.services.bird.enable or false then
          builtins.elem ''iifname "zt-slk0" accept'' forwardLines
          && builtins.elem ''oifname "zt-slk0" accept'' forwardLines
        else
          !(builtins.elem ''iifname "zt-slk0" accept'' forwardLines)
          && !(builtins.elem ''oifname "zt-slk0" accept'' forwardLines);
      dn42Scoped =
        !(hasRule ''iifname "dn42-*" accept'')
        && !(hasRule ''oifname "dn42-*" accept'')
        && (!host.networks.dn42.enable || (
          builtins.elem ''iifname "dn42-*" counter drop'' earlyInput
          && builtins.elem ''iifname "dn42-*" counter drop'' earlyForward
          && builtins.elem ''oifname "dn42-*" counter drop'' earlyForward
        ));
      dn42PeerRules =
        let
          actual = lib.filter (lib.hasInfix "tcp dport 179") (chainLines "dn42_input");
          expected = lib.concatLists (lib.mapAttrsToList
            (peerName: peer:
              let
                a = peer.addressing;
                rule = family: remote: local: lib.optional (remote != null && local != null)
                  ''iifname "dn42-${peerName}" ${family} saddr ${remote} ${family} daddr ${local} tcp dport 179 accept'';
              in
              lib.optionals (!peer.peering.mpbgp) (rule "ip" a.peerIPv4 a.myIPv4)
              ++ rule "ip6" a.peerIPv6 a.myIPv6
              ++ rule "ip6" a.peerIPv6LinkLocal a.myIPv6LinkLocal)
            dn42Peers);
        in
        lib.sort builtins.lessThan actual == lib.sort builtins.lessThan expected
        && (dn42Peers == { } || (
          lib.any (lib.hasSuffix "jump dn42_input") earlyInput
          && lib.any (lib.hasSuffix "jump dn42_from_peer") earlyForward
          && lib.any (lib.hasSuffix "jump dn42_from_slk") earlyForward
          && hasRule "ip6 saddr @dn42_exclude6 counter drop"
          && hasRule "ip6 daddr @dn42_exclude6 counter drop"
        ));
      noBlanketTailscaleAccess =
        !(hasRule ''iifname "tailscale0" accept'')
        && !(hasRule ''oifname "tailscale0" accept'');
      tailscaleDirectPortOpen =
        !config.services.tailscale.enable
        || (
          builtins.elem config.services.tailscale.port config.networking.firewall.allowedUDPPorts
          && hasRule ''iifname "zt-slk0" udp dport ${toString config.services.tailscale.port} drop''
        );
      lokiNetScoped = !host.networks.loki-net.enable || hasRule "ip6 saddr 2a0e:aa07:e220::/44 accept";
      podmanScoped =
        !(hasRule ''iifname "podman*" accept'')
        && !(hasRule ''oifname "podman*" ct status dnat accept'')
        && (!config.virtualisation.podman.enable || (
          builtins.elem ''iifname "podman*" jump podman_input'' earlyInput
          && builtins.elem ''iifname "podman*" jump podman_out'' earlyForward
          && builtins.elem ''oifname "podman*" counter drop'' earlyForward
          && lib.all (chain: lib.last (chainLines chain) == "counter drop") [ "podman_input" "podman_out" ]
          && lib.sort builtins.lessThan config.networking.nftables.podmanHttpsClients == [ "10.88.0.250" "10.89.0.250" ]
        ));
      preservesDynamicTables = !config.networking.nftables.flushRuleset;
    }
  )
  outputs.nixosConfigurations

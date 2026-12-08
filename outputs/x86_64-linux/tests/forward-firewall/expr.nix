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
      inputSections = lib.splitString "chain input {" ruleset;
      inputLines =
        if lib.length inputSections == 2 then
          lib.filter
            (
              line: line != "" && !lib.hasPrefix "#" line
            )
            (map lib.trim (takeUntilChainEnd (lib.splitString "\n" (lib.last inputSections))))
        else
          [ ];
      forwardSections = lib.splitString "chain forward {" ruleset;
      forwardLines =
        if lib.length forwardSections == 2 then
          lib.filter
            (
              line: line != "" && !lib.hasPrefix "#" line
            )
            (map lib.trim (takeUntilChainEnd (lib.splitString "\n" (lib.last forwardSections))))
        else
          [ ];
    in
    {
      dropsInvalidTraffic = hasRule "ct state invalid drop";
      allowsEstablishedTraffic = hasRule "ct state { established, related } accept";
      terminalDefaultDrop = forwardLines != [ ] && lib.last forwardLines == "counter drop";
      noUnconditionalAccept = !(builtins.elem "accept" forwardLines);
      noBlanketZerotierAccess =
        !(builtins.elem ''iifname "zt-slk0" accept'' inputLines)
        && !(builtins.elem ''oifname "zt-slk0" accept'' inputLines);
      slkOspfAllowed =
        if config.services.bird.enable or false then
          hasRule ''iifname "zt-slk0" meta l4proto ospf accept''
        else
          !(hasRule ''meta l4proto ospf accept'');
      slkRoutedForward =
        if config.services.bird.enable or false then
          builtins.elem ''iifname "zt-slk0" accept'' forwardLines
          && builtins.elem ''oifname "zt-slk0" accept'' forwardLines
        else
          !(builtins.elem ''iifname "zt-slk0" accept'' forwardLines)
          && !(builtins.elem ''oifname "zt-slk0" accept'' forwardLines);
      dn42Scoped = !host.networks.dn42.enable || hasRule ''iifname "dn42-*" accept'';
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
      podmanScoped = !(config.virtualisation.podman.enable or false) || hasRule ''iifname "podman*" accept'';
      preservesDynamicTables = !config.networking.nftables.flushRuleset;
    }
  )
  outputs.nixosConfigurations

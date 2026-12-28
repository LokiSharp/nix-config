{ mylib
, config
, lib
, ...
}:
let
  configLib = mylib.withConfig config;
in
{
  services.tailscale = {
    enable = configLib.this.features.tailscale.enable;
    interfaceName = "tailscale0";
    # Let peers reach UDP 41641 so direct paths can form. The shared firewall
    # still drops that port when it arrives on zt-slk0.
    openFirewall = true;
  };

  # Do not accept every packet on tailscale0. These hosts do not advertise
  # subnet or exit routes, so forwarded tailnet traffic is not required.
  # Home SSH filters VPS sources in home-ssh.nix. Published web ports, ICMP and
  # UDP 41641 stay open. Exporter ports are limited to Server-NixOS here.
  # PeerAPI and Taildrop listen on runtime ports and get no blanket exception.

  deployment.healthChecks.requiredUnits = lib.optional config.services.tailscale.enable "tailscaled";

  systemd.services.tailscaled.serviceConfig = {
    NotifyAccess = "all";
    LogFilterPatterns = [
      "~^monitor: RTM_(NEW|DEL)ROUTE:"
    ];
  };
}

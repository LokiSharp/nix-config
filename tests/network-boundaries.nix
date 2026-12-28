{ router, server, tailscale, slk-net }:
let
  rules = config: ''
    table inet filter {
      ${config.networking.nftables.tables.filter.content}
    }
  '';
in
{
  name = "network-boundaries";
  requiredFeatures.kvm = false;
  globalTimeout = 300;
  nodes.machine = { lib, pkgs, ... }: {
    virtualisation = {
      memorySize = 1280;
      vlans = [ ];
      qemu.networkingOptions = lib.mkForce [ "-nic none" ];
    };
    environment.systemPackages = [ pkgs.iproute2 pkgs.iputils pkgs.nftables pkgs.procps pkgs.python3 pkgs.wireguard-tools ];
    environment.etc = {
      "router.nft".text = rules router;
      "server.nft".text = rules server;
      "vps.json".text = builtins.toJSON { inherit tailscale slk-net; };
    };
  };
  testScript = ''
    from datetime import timedelta

    machine.start()
    machine.wait_for_unit("multi-user.target")
    print(machine.succeed("python3 -u ${./network-boundaries.py}", timeout=timedelta(seconds=230)))
  '';
}

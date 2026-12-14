{ lib
, mysecrets
, myvars
, disko
, ...
}:
let
  hostName = "VM-NixOS";
in
{
  imports = [
    disko.nixosModules.default
    ./disko-fs.nix
    ./impermanence.nix
    ./agy-sandbox.nix
    ../../secrets/healthcheck-client.nix
  ];

  systemd.network.enable = true;
  networking = {
    inherit hostName;
    useNetworkd = true;
    useDHCP = true;
    inherit (myvars.networking) nameservers;
  };

  services.resolved = {
    enable = true;
    settings.Resolve.Domains = [ "lan" ];
  };

  sops = {
    secrets.factorio-rcon-password = {
      sopsFile = "${mysecrets}/server/factorio-rcon-password.yaml";
      key = "password";
      owner = myvars.username;
      mode = "0400";
    };
    secrets.factorio-rcon-password-test = {
      sopsFile = "${mysecrets}/server/factorio-rcon-password-test.yaml";
      key = "password";
      owner = myvars.username;
      mode = "0400";
    };
  };

  users.users = {
    ${myvars.username} = {
      linger = true;
      # Herdr on the phone. Only this user on this VM.
      openssh.authorizedKeys.keys = [
        "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIHEG46HJc05EL210Ljgohz5I6aTLbKmoxVnBZYN4JAxe herdr-mobile"
      ];
    };
    # The shared user module copies the user's keys onto root. Keep root on the global keys.
    root.openssh.authorizedKeys.keys = lib.mkForce myvars.sshAuthorizedKeys;
  };

  # This value determines the NixOS release from which the default
  # settings for stateful data, like file locations and database versions
  # on your system were taken. It‘s perfectly fine and recommended to leave
  # this value at the release version of the first install of this system.
  # Before changing this value read the documentation for this option
  # (e.g. man configuration.nix or on https://nixos.org/nixos/options.html).
  system.stateVersion = "24.05"; # Did you read the comment?
}

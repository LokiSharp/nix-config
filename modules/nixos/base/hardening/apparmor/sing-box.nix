{ config
, lib
, mylib
, pkgs
, ...
}:
{
  config = mylib.apparmor.mkPolicy {
    inherit config;
    name = "sing-box";
    enable = config.services.sing-box.enable && config.sops.templates ? "sing-box.json";
    profile = ''
      ${mylib.apparmor.profileHeader}

      ${pkgs.sing-box}/bin/sing-box {
        #include <abstractions/base>
        #include <abstractions/nameservice>
        #include <abstractions/openssl>

        capability net_bind_service,

        network inet,
        network inet6,
        network netlink raw,

        # Nix store
        ${mylib.apparmor.nixStoreRead}

        # Executables
        ${pkgs.sing-box}/bin/sing-box mr,

        # Configuration and certificates
        ${config.sops.templates."sing-box.json".path} r,
        /run/secrets.d/*/rendered/sing-box.json r,
        ${lib.optionalString (config.sops.secrets ? PROXY_HY2_CERT) ''
          ${config.sops.secrets.PROXY_HY2_CERT.path} r,
          ${config.sops.secrets.PROXY_HY2_KEY.path} r,
          /run/secrets.d/*/PROXY_HY2_CERT r,
          /run/secrets.d/*/PROXY_HY2_KEY r,
        ''}
        /etc/resolv.conf r,
        /etc/nsswitch.conf r,
        /etc/ssl/certs/** r,
        /etc/static/ssl/certs/** r,

        # State and runtime
        /var/lib/sing-box/** rw,
        /run/sing-box/** rw,

        # Go runtime startup and listen backlog discovery.
        owner /proc/[0-9]*/{cgroup,mountinfo} r,
        /proc/sys/net/core/somaxconn r,
        /proc/sys/net/ipv4/ip_forward r,
        /proc/sys/net/ipv6/conf/all/forwarding r,
      }
    '';
  };
}

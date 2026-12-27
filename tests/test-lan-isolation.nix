{ testConfig }:
{
  name = "test-lan-isolation";
  requiredFeatures.kvm = false;
  globalTimeout = 300;

  nodes.machine = { pkgs, ... }: {
    virtualisation.memorySize = 1280;
    environment.systemPackages = [ pkgs.bird3 pkgs.iproute2 pkgs.iputils pkgs.nftables pkgs.procps ];
    environment.etc = {
      "test-filter.nft".text = ''
        table inet filter {
          ${testConfig.networking.nftables.tables.filter.content}
        }
      '';
      "test-bird.conf".text = testConfig.services.bird.config;
      "bird/roa_dn42.conf".text = "";
      "bird/roa_dn42_v6.conf".text = "";
    };
  };

  testScript = ''
    import re

    machine.start()
    machine.wait_for_unit("multi-user.target")
    router = "ip netns exec router "
    # The router namespace has no connection to the guest's uplink.
    links = {
        "lan": ("ens18", "192.0.2", "fd00:1234:5678:1"),
        "slk": ("zt-slk0", "198.18.0", "fdbc:f9dc:67ad"),
        "dn42": ("dn42-lab", "172.21.1", "fd42:1:2:3"),
        "tail": ("tailscale0", "100.64.1", "fd7a:115c:a1e0:1"),
        "wan": ("uplink", "203.0.113", "2001:db8:abcd:1"),
    }
    machine.succeed("ip netns add router", "ip -n router link set lo up")
    for name, (iface, v4, v6) in links.items():
        machine.succeed(
            f"ip netns add {name}",
            f"ip -n router link add {iface} type veth peer name eth0 netns {name}",
            f"ip -n router link set {iface} up",
            f"ip -n {name} link set lo up",
            f"ip -n {name} link set eth0 up",
            f"ip -n router addr add {v4}.10/24 dev {iface}",
            f"ip -n router addr add {v6}::10/64 dev {iface} nodad",
            f"ip -n {name} addr add {v4}.11/24 dev eth0",
            f"ip -n {name} addr add {v6}::11/64 dev eth0 nodad",
            f"ip -n {name} route add default via {v4}.10",
            f"ip -n {name} -6 route add default via {v6}::10",
        )

    machine.succeed(router + "sysctl -qw net.ipv4.ip_forward=1 net.ipv6.conf.all.forwarding=1")

    def ping(src: str, dst: str, version: int, ident: int = 31000) -> str:
        _, v4, v6 = links["lan" if dst == "router" else dst]
        suffix = "10" if dst == "router" else "11"
        addr = (v4 + "." if version == 4 else v6 + "::") + suffix
        return f"ip netns exec {src} ping -{version} -e {ident} -c 1 -W 1 {addr}"

    paths = [(src, dst) for peer in ("slk", "dn42", "tail")
             for src, dst in (("lan", peer), (peer, "lan"))]
    with subtest("verify routing and establish tracked flows before installing the filter"):
        machine.succeed(
            router + "nft add table inet probe",
            router + "nft 'add chain inet probe track { type filter hook forward priority -10; }'",
            router + "nft add rule inet probe track ct state established counter",
        )
        for src, dst in paths:
            for version in [4, 6]:
                machine.wait_until_succeeds(ping(src, dst, version), timeout=12)

    def established() -> int:
        rules = machine.succeed(router + "nft list chain inet probe track")
        return int(re.findall(r"counter packets (\d+)", rules)[0])

    with subtest("block both directions before established or overlay accepts"):
        machine.succeed(router + "nft -f /etc/test-filter.nft")
        before = established()
        for src, dst in paths:
            for version in [4, 6]:
                code, output = machine.execute(ping(src, dst, version))
                assert code == 1, (src, dst, version, code, output)
        assert established() > before, "no tracked packets reached the forward hook"
        for src, dst in [("lan", "slk"), ("slk", "lan")]:
            for version in [4, 6]:
                code, output = machine.execute(ping(src, dst, version, ident=31001))
                assert code == 1, (src, dst, version, code, output)
        rules = machine.succeed(router + "nft list chain inet filter forward")
        counters = re.findall(r'[io]ifname "ens18" counter packets (\d+)', rules)
        assert len(counters) == 2 and min(map(int, counters)) >= 8, rules

    with subtest("deny undeclared DN42 links and preserve unrelated routing"):
        for version in [4, 6]:
            machine.succeed(ping("lan", "router", version), ping("router", "lan", version),
                            ping("slk", "wan", version), ping("wan", "slk", version))
            machine.fail(ping("slk", "dn42", version), ping("dn42", "slk", version))

    with subtest("keep kernel LAN routes local even when they match DN42 export ranges"):
        machine.succeed(
            "ip -n router link add dummy0 type dummy",
            "ip -n router link set dummy0 up",
            "ip -n router addr add 172.20.190.10/24 dev dummy0",
            "ip -n router addr add fd6a:11d4:cacb::10/128 dev dummy0 nodad",
            "ip -n router route add 172.20.240.0/24 via 192.0.2.11 dev ens18 proto static",
            "ip -n router -6 route add fd00:1234:5678::/48 via fd00:1234:5678:1::11 dev ens18 proto ra",
            "ip -n router -6 route add fd00:1234:5678:2::/64 dev ens18 proto ra",
            router + "bird -p -c /etc/test-bird.conf",
            router + "bird -c /etc/test-bird.conf -s /run/test-bird.ctl -P /run/test-bird.pid",
        )
        routes = router + "birdc -s /run/test-bird.ctl show route "
        for family, allowed, local in [
            ("v4", "172.20.190.0/24", ["172.20.240.0/24"]),
            ("v6", "fd6a:11d4:cacb::10/128", ["fd00:1234:5678::/48", "fd00:1234:5678:2::/64"]),
        ]:
            for prefix in local:
                machine.wait_until_succeeds(routes + f"protocol sys_kernel_{family} | grep -F '{prefix}'", timeout=45)
            export = routes + "export slk_ospf_" + family
            machine.wait_until_succeeds(export + f" | grep -F '{allowed}'", timeout=45)
            advertised = machine.succeed(export)
            assert all(prefix not in advertised for prefix in local), advertised
  '';
}

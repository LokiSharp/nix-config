"""Exercise the rendered filters with TCP/UDP endpoints on disconnected links."""

import json
import subprocess
import sys


def run(*args):
    subprocess.run(args, check=True)


def host(ns, *args):
    return ["ip", "netns", "exec", ns, *args]


def network(name):
    run("ip", "netns", "add", name)
    run("ip", "-n", name, "link", "set", "lo", "up")
    run(*host(name, "sysctl", "-qw", "net.ipv4.conf.all.rp_filter=0",
              "net.ipv4.conf.default.rp_filter=0", "net.ipv4.ip_forward=1",
              "net.ipv6.conf.all.forwarding=1"))


def addr(ns, dev, address):
    flags = ["nodad"] if ":" in address else []
    run("ip", "-n", ns, "addr", "add", address, "dev", dev, *flags)


def route(ns, address, via):
    run("ip", "-n", ns, "route", "add", address, "via", via, "dev", "eth0")


def tunnel(root, name, peer, offset):
    # WireGuard transports IP directly. A plain Ethernet veth on the inside
    # would require an extra IPv6 neighbour-discovery exception.
    underlay = "under-" + peer
    run("ip", "-n", root, "link", "add", underlay, "type", "veth",
        "peer", "name", "wire", "netns", peer)
    keys = [subprocess.check_output(["wg", "genkey"]) for _ in range(2)]
    public = [subprocess.check_output(["wg", "pubkey"], input=k).decode().strip()
              for k in keys]
    for i, (ns, wg, eth) in enumerate(((root, name, underlay), (peer, "eth0", "wire"))):
        addr(ns, eth, f"192.0.2.{offset + i}/31")
        run("ip", "-n", ns, "link", "set", eth, "up")
        run("ip", "-n", ns, "link", "add", wg, "type", "wireguard")
        subprocess.run(host(ns, "wg", "set", wg, "private-key", "/dev/stdin",
                            "listen-port", str(51000 + offset), "peer", public[1-i],
                            "endpoint", f"192.0.2.{offset + 1-i}:{51000+offset}",
                            "allowed-ips", "0.0.0.0/0,::/0"), input=keys[i], check=True)


def link(root, name, peer, v4, v6, bridge=None):
    network(peer)
    if name.startswith("dn42-"):
        tunnel(root, name, peer, 10 if peer == "chimon" else 20)
    else:
        run("ip", "-n", root, "link", "add", name, "type", "veth",
            "peer", "name", "eth0", "netns", peer)
    if bridge:
        run("ip", "-n", root, "link", "set", name, "master", bridge)
    run("ip", "-n", root, "link", "set", name, "up")
    run("ip", "-n", peer, "link", "set", "eth0", "up")
    for gateway, endpoint in (v4, v6):
        if not bridge:
            addr(root, name, gateway)
        addr(peer, "eth0", endpoint)
        dest = "::/0" if ":" in endpoint else "0.0.0.0/0"
        route(peer, dest, gateway.split("/")[0])


def alias(root, peer, address, via):
    addr(peer, "lo", address)
    run("ip", "-n", root, "route", "add", address, "via", via)


def management_paths(root, index, slk, tail):
    # Each link carries a trusted client and a separate registered VPS.
    # Bind sources explicitly so the kernel cannot pick the wrong alias.
    with open("/etc/vps.json") as f:
        vps = json.load(f)
    allowed, denied = [], []
    for peer, iface, net, v4, v6 in [
        (slk, "zt-slk0", "slk-net", "198.18.0.", "fdbc:f9dc:67ad::"),
        (tail, "tailscale0", "tailscale", "100.64.0.", "fd7a:115c:a1e0::"),
    ]:
        link(root, iface, peer,
             (f"{v4}{index}/24", f"{v4}11/24"),
             (f"{v6}{index}/64", f"{v6}11/64"))
        for family, prefix in [("IPv4", v4), ("IPv6", v6)]:
            trusted, dst = prefix + "11", f"{prefix}{index}"
            source = vps[net][family]
            alias(root, peer, source, trusted)
            allowed.extend([(peer, dst, 22, trusted), (peer, dst, 443, source)])
            denied.append((peer, dst, 22, source))
    return allowed, denied


# All test listeners echo a fixed payload. No service credentials are used.
listener = """
import selectors, socket, sys
selector = selectors.DefaultSelector()
for port in sys.argv[1:]:
    s = socket.socket(socket.AF_INET6)
    s.setsockopt(socket.IPPROTO_IPV6, socket.IPV6_V6ONLY, 0)
    s.bind(("::", int(port)))
    s.listen()
    selector.register(s, selectors.EVENT_READ, "accept")
ports = list(map(int, sys.argv[1:]))
dns = ("172.20.190.53", "fd6a:11d4:cacb::53") if 179 in ports else ("10.88.0.1", "10.89.0.1")
for address in dns if 53 in ports else ():
    s = socket.socket(socket.AF_INET6 if ":" in address else socket.AF_INET, socket.SOCK_DGRAM)
    s.bind((address, 53))
    selector.register(s, selectors.EVENT_READ, "udp")
print("ready", flush=True)
while True:
    for key, _ in selector.select():
        s = key.fileobj
        if key.data == "accept":
            c, _ = s.accept()
            selector.register(c, selectors.EVENT_READ, "echo")
        elif key.data == "udp":
            payload, source = s.recvfrom(16)
            s.sendto(payload, source)
        else:
            try:
                payload = s.recv(16)
                if payload:
                    s.sendall(payload)
                    continue
            except ConnectionError:
                pass
            selector.unregister(s)
            s.close()
"""
client = """
import socket, sys
dst, port, src, mode = sys.argv[1:]
s = socket.socket(socket.AF_INET6 if ":" in dst else socket.AF_INET,
                  socket.SOCK_DGRAM if mode == "udp" else socket.SOCK_STREAM)
s.settimeout(1)
if src:
    s.bind(socket.getaddrinfo(src, 0, s.family, s.type)[0][4])
def check():
    try:
        s.sendall(b"probe")
        assert s.recv(16) == b"probe"
        return "ok"
    except TimeoutError:
        return "blocked"
try:
    s.connect(socket.getaddrinfo(dst, int(port), s.family, s.type)[0][4])
except TimeoutError:
    print("blocked", flush=True)
    sys.exit()
print(check(), flush=True)
if mode == "keep" and input() == "repeat":
    print(check(), flush=True)
"""


def start(ns, code, *args):
    return subprocess.Popen(
        host(ns, sys.executable, "-u", "-c", code, *map(str, args)),
        stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True,
    )


servers = []


def service(ns, *ports):
    process = start(ns, listener, *ports)
    assert process.stdout.readline().strip() == "ready", ns
    servers.append(process)


def connect(ns, dst, port, src="", mode="tcp", expected="ok"):
    proc = start(ns, client, dst, port, src, mode)
    actual = proc.stdout.readline().strip()
    assert actual == expected, (ns, dst, port, src, mode, expected, actual)
    if mode == "keep":
        return proc
    assert proc.wait(timeout=4) == 0


def verify(ns, allows, blocks, tracked, preserved=()):
    print(ns, "validate endpoints before filtering", len(allows), len(blocks))
    # Activate connection tracking before opening sockets, including on
    # the encapsulated UDP path. Do not assign any verdict in this table.
    run(*host(ns, "nft", "add", "table", "inet", "observe"))
    run(*host(ns, "nft", "add chain inet observe track { type filter hook prerouting priority -10; }"))
    run(*host(ns, "nft", "add rule inet observe track ct state established counter"))
    for test in allows + blocks:
        connect(*test)
    existing = [connect(*test, mode="keep") for test in tracked]
    retained = [connect(*test, mode="keep") for test in preserved]
    run(*host(ns, "nft", "-f", f"/etc/{ns}.nft"))
    for test, proc in zip(preserved, retained):
        result = proc.communicate("repeat\n", timeout=5)[0].strip()
        assert proc.returncode == 0 and result == "ok", (test, result)
    for test, proc in zip(tracked, existing):
        result = proc.communicate("repeat\n", timeout=5)[0].strip()
        assert proc.returncode == 0 and result == "blocked", (test, result)
    print(ns, "established connections now blocked", len(existing))
    for test in blocks:
        connect(*test, expected="blocked")
    for test in allows:
        connect(*test)
    print(ns, "blocked paths", len(blocks), "preserved paths", len(allows))


network("router")
link("router", "dn42-chimon", "chimon",
     ("172.21.65.160/31", "172.21.65.161/31"),
     ("fdc4:c9b0:e83e:392::2/64", "fdc4:c9b0:e83e:392::1/64"))
link("router", "dn42-sunnet", "sunnet",
     ("172.21.100.191/31", "172.21.100.190/31"),
     ("fd42:bb::1/64", "fd42:bb::2/64"))
router_allowed, router_ssh = management_paths("router", 2, "slk", "router-tail")
link("router", "ens3", "public",
     ("203.0.114.1/24", "203.0.114.2/24"),
     ("2001:db9::1/64", "2001:db9::2/64"))
addr("router", "dn42-sunnet", "fe80::3888/64")
addr("sunnet", "eth0", "fe80::3088:190/64")
for address in ("172.20.190.2", "fd6a:11d4:cacb::2", "172.20.190.53", "fd6a:11d4:cacb::53"):
    addr("router", "lo", address)
alias("router", "slk", "172.20.190.3", "198.18.0.11")
alias("router", "slk", "fd6a:11d4:cacb::3", "fdbc:f9dc:67ad::11")
alias("router", "chimon", "172.22.6.1", "172.21.65.161")
alias("router", "sunnet", "fdbc:f9dc:67ad:99::2", "fd42:bb::2")
alias("router", "sunnet", "10.89.0.2", "172.21.100.190")
alias("router", "public", "2a0e:aa07:e220:99::2", "2001:db9::2")
service("router", 22, 53, 179, 443, 9100)
service("sunnet", 22, 179, 443)
for name in ("chimon", "public", "slk"):
    service(name, 22, 443)
verify("router", [
    ("chimon", "172.20.190.2", 179),
    ("chimon", "fd6a:11d4:cacb::2", 179),
    ("sunnet", "fe80::3888%eth0", 179, "fe80::3088:190%eth0"),
    ("router", "fe80::3088:190%dn42-sunnet", 179, "fe80::3888%dn42-sunnet"),
    ("chimon", "172.20.190.53", 53, "172.22.6.1", "udp"),
    ("sunnet", "fd6a:11d4:cacb::53", 53, "", "udp"),
    ("sunnet", "172.20.190.53", 53),
    ("chimon", "fd6a:11d4:cacb::53", 53),
    ("chimon", "172.21.100.190", 443),
    ("sunnet", "fdc4:c9b0:e83e:392::1", 443),
    ("slk", "172.21.65.161", 443, "172.20.190.3"),
    ("slk", "fd42:bb::2", 443, "fd6a:11d4:cacb::3"),
    ("router", "172.21.65.161", 443, "172.20.190.2"),
    ("public", "203.0.114.1", 22),
    ("public", "2001:db9::1", 22),
    *router_allowed,
], [
    *router_ssh,
    ("chimon", "172.20.190.2", 179, "172.22.6.1"),
    ("sunnet", "172.20.190.2", 179),
    ("sunnet", "172.20.190.53", 179),
    ("chimon", "172.20.190.2", 22),
    ("chimon", "198.18.0.2", 443),
    ("sunnet", "fd6a:11d4:cacb::2", 9100),
    ("sunnet", "fdbc:f9dc:67ad::2", 53),
    ("chimon", "198.18.0.3", 22),
    ("sunnet", "fdbc:f9dc:67ad::3", 443),
    ("chimon", "172.20.190.3", 22),
    ("sunnet", "fd6a:11d4:cacb::3", 443),
    ("slk", "172.21.65.161", 443),
    ("chimon", "203.0.114.2", 443),
    ("sunnet", "2a0e:aa07:e220:99::2", 443),
    ("chimon", "fdbc:f9dc:67ad:99::2", 443),
    ("chimon", "10.89.0.2", 443),
    ("sunnet", "172.20.190.53", 53, "10.89.0.2"),
    ("sunnet", "fd6a:11d4:cacb::53", 53, "fdbc:f9dc:67ad:99::2"),
], [
    ("chimon", "172.20.190.2", 22),
    ("sunnet", "fd6a:11d4:cacb::3", 443),
], preserved=router_ssh)
for address in ("172.20.190.2", "fd6a:11d4:cacb::2", "172.20.190.3", "fd6a:11d4:cacb::3"):
    run(*host("chimon", "ping", "-c", "1", "-W", "2", address))

# Both Podman networks use Linux bridges. Redis and the app share one.
network("server")
for index in (0, 1):
    br = f"podman{index}"
    run("ip", "-n", "server", "link", "add", br, "type", "bridge")
    run("ip", "-n", "server", "link", "set", br, "up")
    addr("server", br, f"10.{88+index}.0.1/24")
    addr("server", br, f"fd00:{index}::1/64")
for name, index, last in (("home", 0, 250), ("app", 1, 250), ("redis", 1, 2)):
    link("server", "v-" + name, name,
         (f"10.{88+index}.0.1/24", f"10.{88+index}.0.{last}/24"),
         (f"fd00:{index}::1/64", f"fd00:{index}::{last}/64"), f"podman{index}")
link("server", "ens18", "lan",
     ("192.168.0.12/24", "192.168.0.11/24"),
     ("2001:db9:1::1/64", "2001:db9:1::2/64"))
server_allowed, server_ssh = management_paths("server", 12, "admin", "tail")
for address in ("203.0.114.8", "169.254.169.254", "172.20.190.2"):
    alias("server", "lan", address, "192.168.0.11")
service("server", 22, 53, 443, 5432, 9100)
service("lan", 22, 80, 443)
service("tail", 443)
service("admin", 443)
service("redis", 6379)
service("home", 3000)
service("app", 8080)
# Model the two host-only mappings and a stray externally forwarded port.
run(*host("server", "sysctl", "-qw", "net.ipv4.conf.all.route_localnet=1"))
subprocess.run(host("server", "nft", "-f", "-"), check=True, text=True, input="""
table ip mappings {
    chain output {
        type nat hook output priority dstnat;
        ip daddr 127.0.0.1 tcp dport 54401 dnat to 10.88.0.250:3000
        ip daddr 127.0.0.1 tcp dport 8080 dnat to 10.89.0.250:8080
    }
    chain prerouting {
        type nat hook prerouting priority dstnat;
        iifname "ens18" tcp dport 8443 dnat to 10.89.0.250:8080
    }
    chain postrouting {
        type nat hook postrouting priority srcnat;
        ip saddr 127.0.0.1 oifname "podman*" masquerade
    }
}
""")
verify("server", [
    ("home", "10.88.0.1", 53, "", "udp"),
    ("home", "10.88.0.1", 443),
    ("home", "192.168.0.12", 443),
    ("app", "10.89.0.1", 53),
    ("app", "10.89.0.1", 53, "", "udp"),
    ("app", "10.89.0.1", 5432),
    ("app", "10.89.0.2", 6379),
    ("server", "127.0.0.1", 54401),
    ("server", "127.0.0.1", 8080),
    ("app", "203.0.114.8", 443),
    ("home", "203.0.114.8", 443),
    ("lan", "192.168.0.12", 22),
    *server_allowed,
], [
    *server_ssh,
    ("redis", "10.89.0.1", 5432),
    ("redis", "203.0.114.8", 443),
    ("app", "10.89.0.1", 22),
    ("app", "10.88.0.1", 53),
    ("app", "192.168.0.12", 443),
    ("app", "192.168.0.11", 443),
    ("app", "2001:db9:1::2", 443),
    ("app", "169.254.169.254", 443),
    ("app", "172.20.190.2", 443),
    ("app", "198.18.0.11", 443),
    ("app", "fd7a:115c:a1e0::11", 443),
    ("app", "203.0.114.8", 22),
    ("app", "203.0.114.8", 80),
    ("home", "10.89.0.2", 6379),
    ("home", "10.89.0.1", 5432),
    ("home", "10.88.0.1", 9100),
    ("home", "100.64.0.11", 443),
    ("lan", "192.168.0.12", 8443),
], [
    ("app", "192.168.0.11", 443),
    ("home", "10.88.0.1", 22),
], preserved=server_ssh)
for process in servers:
    process.terminate()
    process.wait(timeout=5)

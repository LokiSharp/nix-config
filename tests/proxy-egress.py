"""Test real TCP/QUIC proxying and service-user isolation on disconnected veths."""

import json
import os
import secrets
import shlex
import subprocess
import time
import uuid
from pathlib import Path


def run(cmd):
    return subprocess.check_output(shlex.split(cmd), text=True).strip()


def start(cmd):
    return subprocess.Popen(
        shlex.split(cmd), stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL
    )


def fetch(url, prefix="", success=True):
    cmd = prefix + "curl -gfsS -o /dev/null --max-time 6 --noproxy '' " + url
    result = subprocess.run(
        shlex.split(cmd), capture_output=True, text=True, check=False
    )
    assert (result.returncode == 0) == success, (cmd, result.returncode, result.stderr)


def connect(url, port, success=True):
    fetch(url, peer + f"env ALL_PROXY=socks5h://127.0.0.1:{port} ", success)


def udp_echo(address, prefix=""):
    probe = """
import socket
import sys
s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
s.settimeout(1)
s.connect((sys.argv[1], 8080))
try:
    s.send(b"test")
    assert s.recv(16) == b"test"
except (ConnectionRefusedError, PermissionError, TimeoutError):
    sys.exit(42)
"""
    result = subprocess.run(
        shlex.split(prefix) + ["python3", "-c", probe, address], check=False
    )
    assert result.returncode in (0, 42)
    return result.returncode == 0


peer = "ip netns exec peer "
as_proxy = "setpriv --reuid=sing-box --regid=sing-box --clear-groups "
run("ip netns add peer")
run("ip -n peer link set lo up")
for name, a, b in [
    ("wan0", "203.0.114.1", "203.0.114.2"),
    ("tailscale0", "100.100.100.101", "100.100.100.100"),
]:
    run(f"ip link add {name} type veth peer name {name} netns peer")
    run(f"ip link set {name} up")
    run(f"ip -n peer link set {name} up")
    run(f"ip addr add {a}/24 dev {name}")
    run(f"ip -n peer addr add {b}/24 dev {name}")

run("ip -6 addr add 2001:db9:1::1/64 dev wan0 nodad")
run("ip -n peer -6 addr add 2001:db9:1::2/64 dev wan0 nodad")
run("ip route add default via 203.0.114.2")
run("ip -n peer route add default via 203.0.114.1")
for addr in ["192.168.123.2", "198.18.0.12", "169.254.169.254", "172.20.190.2"]:
    run(f"ip -n peer addr add {addr}/32 dev wan0")
    run(f"ip route add {addr}/32 via 203.0.114.2")
for addr in ["fd42::2", "2001:db9:abcd:1::2", "2a0e:aa07:e220:1::2"]:
    run(f"ip -n peer addr add {addr}/128 dev wan0 nodad")
    run(f"ip -6 route add {addr}/128 via 2001:db9:1::2")

print("Check that nftables starts independently of the local proxy prefix")
run("systemctl is-active nftables")
assert subprocess.run(["systemctl", "start", "sing-box"], check=False).returncode != 0
assert run("systemctl show sing-box -p AssertResult --value") == "no"
print("Load an operator-supplied IPv6 prefix and reload the production rules")
folder = Path("/var/lib/sing-box-egress")
folder.mkdir(mode=0o700, exist_ok=True)
(folder / "home-v6.nft").write_text("elements = { 2001:db9:abcd::/56 };\n")
run("systemctl reload nftables")
assert "2001:db9:abcd::/56" in run("nft list set inet proxy_egress home6")

# The peer acts as a public web server, several protected services, and a
# TLS origin for the REALITY handshake. No external network is attached.
os.chdir("/run")
for port in [8080, 53]:
    start(peer + f"python3 -m http.server {port} --bind :: --directory /var/empty")
start("python3 -m http.server 8081 --bind 127.0.0.1 --directory /var/empty")
udp_server = """
import socket
import sys
s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
s.bind((sys.argv[1], 8080))
while True:
    packet, client = s.recvfrom(16)
    s.sendto(packet, client)
"""
# Bind each UDP socket to the requested address so its replies use the
# correct source even when the peer has multiple addresses on one link.
for address in ["203.0.114.2", "192.168.123.2"]:
    start(peer + "python3 -c " + shlex.quote(udp_server) + " " + address)
run("install -d -m 0755 /run/secrets/rendered /run/secrets.d/2/rendered")
cert = "/run/secrets/PROXY_HY2_CERT"
key = "/run/secrets/PROXY_HY2_KEY"
run(
    f"openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:P-256 -nodes "
    f"-keyout {key} -out {cert} -subj /CN=origin.test -days 1"
)
start(
    peer + "openssl s_server -quiet -accept 443 -www -tls1_3 -groups X25519 "
    f"-alpn h2,http/1.1 -cert {cert} -key {key}"
)
keys = dict(
    line.split(": ") for line in run("sing-box generate reality-keypair").splitlines()
)
sid = secrets.token_hex(8)
user_id = str(uuid.uuid4())
password, obfs = secrets.token_hex(16), secrets.token_hex(16)
config = json.loads(Path("/etc/proxy-template.json").read_text())
vless, hy2 = config["inbounds"]
vless["users"][0]["uuid"] = user_id
vless["tls"]["server_name"] = "origin.test"
reality = vless["tls"]["reality"]
reality.update(private_key=keys["PrivateKey"], short_id=[sid])
reality["handshake"]["server"] = "203.0.114.2"
hy2["users"][0]["password"] = password
hy2["obfs"]["password"] = obfs
hy2["tls"]["server_name"] = "origin.test"
server_file = Path("/run/secrets/rendered/sing-box.json")
server_file.write_text(json.dumps(config))
run(f"chown sing-box {server_file} {key} {cert}")
run(f"chmod 0400 {server_file} {key} {cert}")

print("Start both real inbounds with production systemd restrictions and AppArmor")
run("systemctl start sing-box")
time.sleep(1)
pid = run("systemctl show sing-box -p MainPID --value")
assert int(pid) > 1
status = Path(f"/proc/{pid}/status").read_text()
for field in ["CapEff", "CapBnd", "CapAmb"]:
    assert int(status.split(field + ":")[1].split()[0], 16) == 0x400, field
assert status.split("NoNewPrivs:")[1].split()[0] == "1"
assert "(enforce)" in Path(f"/proc/{pid}/attr/current").read_text()

print("Verify direct connections from the service account, independent of proxy rules")
public = ["http://203.0.114.2:8080/", "http://[2001:db9:1::2]:8080/"]
private = [
    f"http://{addr}:8080/"
    for addr in (
        "192.168.123.2",
        "198.18.0.12",
        "169.254.169.254",
        "172.20.190.2",
        "100.100.100.100",
        "[fd42::2]",
        "[2001:db9:abcd:1::2]",
        "[2a0e:aa07:e220:1::2]",
    )
] + ["http://127.0.0.1:8081/", "http://[::ffff:192.168.123.2]:8080/"]
for url in public + private:
    fetch(url)
    fetch(url, as_proxy, url in public)
# Only the service's DNS exception is allowed. A proxy request for it is denied.
resolver = "http://100.100.100.100:53/"
fetch(resolver, as_proxy)
fetch("http://private.test:8080/")
assert udp_echo("203.0.114.2", as_proxy)
assert udp_echo("192.168.123.2")
assert not udp_echo("192.168.123.2", as_proxy)

client = {
    "log": {"level": "warn"},
    "inbounds": [],
    "outbounds": [
        {
            "type": "vless",
            "uuid": user_id,
            "flow": "xtls-rprx-vision",
            "tls": {
                "enabled": True,
                "server_name": "origin.test",
                "utls": {"enabled": True, "fingerprint": "chrome"},
                "reality": {
                    "enabled": True,
                    "public_key": keys["PublicKey"],
                    "short_id": sid,
                },
            },
        },
        {
            "type": "hysteria2",
            "password": password,
            "obfs": hy2["obfs"],
            "tls": {"enabled": True, "server_name": "origin.test", "insecure": True},
        },
    ],
    "route": {"rules": []},
}
for port, outbound in enumerate(client["outbounds"], 1080):
    tag = outbound["type"]
    outbound.update(tag=tag, server="100.100.100.101", server_port=443)
    client["inbounds"].append(
        {"type": "socks", "tag": str(port), "listen": "127.0.0.1", "listen_port": port}
    )
    client["route"]["rules"].append(
        {"inbound": [str(port)], "action": "route", "outbound": tag}
    )
client_file = Path("/run/secrets.d/2/rendered/sing-box.json")
client_file.write_text(json.dumps(client))
client_process = start(peer + f"sing-box run -c {client_file}")
time.sleep(1)
assert client_process.poll() is None
for port in [1081, 1080]:
    print(
        f"Verify VPN client replies, public traffic and protected destinations on {port}"
    )
    for url in public + ["http://public.test:8080/"]:
        connect(url, port)
    for url in private + [resolver, "http://private.test:8080/"]:
        connect(url, port, False)
    connect(public[0], port)
assert pid == run("systemctl show sing-box -p MainPID --value")

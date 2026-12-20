set -euo pipefail

# Exercise the rendered filter without starting kernel or BGP protocols.
grep -q 'export filter loki_net_export_filter_v6;' "$1"
{
  echo 'router id 192.0.2.1;'
  sed -n '
    /^define LOKI_NET_OWN_NET_IPv6 =/,/^];/p
    /^define BOGON_/,/^];/p
    /^function is_bogon_/,/^}/p
    /^filter loki_net_export_filter_v6 {/,/^};/p
  ' "$1"
  cat <<'BIRD'
protocol static {
  ipv6;
  route ::/0 unreachable;
  route 2606:4700:4700::/48 unreachable;
  route fd00::/8 unreachable;
  route 2a0e:aa07:e220::/44 unreachable;
  route 2a0e:aa07:e220::/48 unreachable;
  route 2a0e:aa07:e220:6::1/128 unreachable;
  route 2a0e:aa07:e230::/48 unreachable;
}
BIRD
} > test.conf

bird -f -c "$PWD/test.conf" -s "$PWD/bird.sock" -P "$PWD/bird.pid" &
pid=$!
trap 'kill "$pid" 2>/dev/null || true' EXIT
for _ in {1..100}; do
  if birdc -s "$PWD/bird.sock" show route > routes 2>/dev/null &&
    [[ $(grep -c unreachable routes) == 7 ]]; then
    break
  fi
  sleep 0.05
done
[[ $(grep -c unreachable routes) == 7 ]]
birdc -s "$PWD/bird.sock" show route filter loki_net_export_filter_v6 > routes
awk '/unreachable/ {print $1}' routes | sort > actual
printf '%s\n' 2a0e:aa07:e220::/48 2a0e:aa07:e220:6::1/128 | sort > expected
diff -u expected actual

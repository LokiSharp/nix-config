#!/usr/bin/env bash
# Exercise the generated Server Caddyfile with loopback-only mock upstreams.
set -euo pipefail
config=$1
mode=$2
work=$(mktemp -d)
cd "$work"
export HOME="$work"
vm=prometheus.slk.moe
am=alertmanager.slk.moe
ovh=127.0.0.2
homepage=127.0.0.3

openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -noenc \
  -subj /CN=localhost -addext "subjectAltName=DNS:$vm,DNS:$am" \
  -keyout key.pem -out cert.pem -days 1
sed -E \
  -e '1a\  admin off\n  default_bind 127.0.0.1' \
  -e 's/http_port 80$/http_port 18080/' \
  -e 's/https_port 443$/https_port 18443/' \
  -e 's|tls [^ ]+ /run/secrets/caddy-ecc-server.key|tls cert.pem key.pem|' \
  -e 's|/var/log/caddy/|./|g' \
  -e 's|127\.0\.0\.1:909([03])|127.0.0.1:1909\1|g' \
  -e "s/198\.18\.0\.7/$ovh/g; s/10\.88\.0\.250/$homepage/g" \
  "$config" > Caddyfile

# Distinct responses prove that requests reach only the intended backend and
# that even authenticated requests do not forward Basic credentials.
cat >> Caddyfile <<'EOF'

http://:19090 {
  @leak header Authorization *
  route {
    respond @leak 500
    respond /health 204
    respond 202
  }
}
http://:19093 {
  @leak header Authorization *
  route {
    respond @leak 500
    respond /-/healthy 204
    respond 201
  }
}
EOF

if [[ $mode == auth ]]; then
  MONITORING_PASSWORD_HASH=$(echo fixture | caddy hash-password --algorithm bcrypt --bcrypt-cost 4)
  export MONITORING_PASSWORD_HASH
  denied=401
else
  unset MONITORING_PASSWORD_HASH
  denied=403
fi
caddy run --config Caddyfile >caddy.log 2>&1 &
pid=$!
trap 'kill "$pid" 2>/dev/null || true; wait "$pid" || true' EXIT
curl_local=(curl -q --noproxy '*' --silent --show-error --connect-timeout 2 --max-time 5
  --cacert cert.pem --output /dev/null --write-out '%{http_code}')
for _ in {1..100}; do
  kill -0 "$pid" 2>/dev/null || { cat caddy.log >&2; exit 1; }
  if "${curl_local[@]}" http://127.0.0.1:19090/ >/dev/null 2>&1; then break; fi
  sleep 0.05
done

check() {
  local expected=$1 host=$2 path=$3 got
  shift 3
  got=$("${curl_local[@]}" --resolve "$host:18443:127.0.0.1" "$@" "https://$host:18443$path")
  if [[ $got != "$expected" ]]; then
    echo "$mode $host$path expected $expected, got $got" >&2
    cat caddy.log >&2
    exit 1
  fi
}

[[ $("${curl_local[@]}" --resolve "$vm:18080:127.0.0.1" -X POST "http://$vm:18080/api/v1/write") == 403 ]]
check "$denied" "$vm" /
check "$denied" "$vm" /api/v1/query
check "$denied" "$vm" /api/v1/write -X POST
check "$denied" "$am" /api/v2/receivers
check "$denied" "$am" /api/v2/silences -X POST
check "$denied" "$vm" /health -H "X-Forwarded-For: $ovh" -H "X-Real-IP: $homepage"
check "$denied" "$am" /-/healthy
check 204 "$vm" /health --interface "$ovh"
check 204 "$vm" /health --interface "$homepage" --head
check 204 "$am" /-/healthy --interface "$ovh"
check "$denied" "$am" /-/healthy --interface "$homepage"
check "$denied" "$vm" /health --interface "$ovh" -X POST
check "$denied" "$vm" '/health?extra=1' --interface "$ovh"
check "$denied" "$vm" /api/v1/query --interface "$ovh"
check "$denied" "$vm" /api/v1/query --interface "$homepage"
check "$denied" "$am" /api/v2/silences --interface "$ovh"
check "$denied" "$vm" /vmui/ -u monitor:wrong

if [[ $mode == auth ]]; then
  check 202 "$vm" /vmui/ -u monitor:fixture
  check 202 "$vm" /api/v1/query -u monitor:fixture -d query=up
  check 202 "$vm" /api/v1/label/job/values -u monitor:fixture
  check 403 "$vm" /snapshot/create -u monitor:fixture
  check 403 "$vm" /api/v1/admin/tsdb/delete_series -u monitor:fixture -X DELETE
  check 201 "$am" /api/v2/receivers -u monitor:fixture
  check 201 "$am" /api/v2/silences -u monitor:fixture -X POST
  for path in /api/v1/write /prometheus/api/v1/write /api/v1/import /write \
      /api/v1/admin/tsdb/delete_series /snapshot/create /-/reload; do
    check 403 "$vm" "$path" -u monitor:fixture -X POST
  done
else
  check 403 "$vm" /vmui/ -u monitor:fixture
  check 403 "$am" /api/v2/receivers -u monitor:fixture
fi
echo "Monitoring ingress checks passed ($mode)"

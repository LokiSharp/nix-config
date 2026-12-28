#!/usr/bin/env bash
set -euo pipefail
probe=$1

# Two members intentionally have the same label and addresses. Authorization
# must be matched by ID, including when the total member count is unchanged.
cat >manifest.json <<'EOF'
{"id":"1234567890000001","name":"SLK-NET","members":{"1111111111":{
  "name":"vm","ipAssignments":["198.18.0.11","fd00::11"],"activeBridge":false,"noAutoAssignIps":true
}}}
EOF

mkdir bin
printf '#!%s\n' "$BASH" >bin/zerotier-cli
cat >>bin/zerotier-cli <<'EOF'
set -euo pipefail
[[ $# == 4 && $1 == -D/var/lib/zerotier-one-controller && $2 == -p9994 && $3 == -j ]]
base=/controller/network/1234567890000001
case "$4" in
  "$base") jq -c '{id,name,private:true}' manifest.json ;;
  "$base/member") jq -c 'map_values(1)' live.json ;;
  "$base/member/1111111111"|"$base/member/2222222222")
    jq -ce --arg id "${4##*/}" '.[$id]' live.json ;;
  *) echo "Unexpected controller endpoint" >&2; exit 1 ;;
esac
EOF
chmod +x bin/zerotier-cli
export PATH="$PWD/bin:$PATH"
jq '
  (.members["1111111111"] + {nwid:.id}) as $vm |
  {"1111111111": ($vm + {id:"1111111111", authorized:true}),
   "2222222222": ($vm + {id:"2222222222", authorized:false})}
' manifest.json >baseline.json

check() {
  jq "$1" baseline.json >live.json
  local status=0
  bash -euo pipefail "$probe" 9994 manifest.json >log 2>&1 || status=$?
  if [[ ($status == 0 && $2 != pass) || ($status != 0 && $2 != fail) ]] || ! grep -Fq "$3" log; then
    echo "Unexpected result for $1 (exit $status)" >&2
    cat log >&2
    exit 1
  fi
  if [[ $2 == fail ]] && grep -q 'controller verified' log; then
    echo "Failure also reported success for $1" >&2
    exit 1
  fi
}

check '.["1111111111"].ipAssignments |= reverse' pass "verified 1 authorized"
check '.["2222222222"].authorized = true' fail "extra=1, missing=0"
check 'del(.["1111111111"])' fail "extra=0, missing=1"
check 'map_values(.authorized |= not)' fail "extra=1, missing=1"
check '.["1111111111"].ipAssignments[1] = "fd00::12"' fail "changed=1"
check '.["1111111111"].activeBridge = true' fail "changed=1"
check '.["2222222222"].id = "1111111111"' fail "Invalid controller member record"
check '.["1111111111"].nwid = "1234567890000002"' fail "Invalid controller member record"

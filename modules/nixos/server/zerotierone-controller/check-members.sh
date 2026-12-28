# The Nix wrapper supplies both arguments. Only GETs against the local controller
# are permitted. zerotier-cli reads the token itself, outside argv and the journal.
port=$1
manifest=$2
network=$(jq -er '.id | select(test("^[a-f0-9]{16}$"))' "$manifest")

controller_get() {
  zerotier-cli -D/var/lib/zerotier-one-controller -p"$port" -j "/controller/network/$network$1"
}

controller_get "" | jq -e --slurpfile want "$manifest" '
  .id == $want[0].id and .name == $want[0].name and .private == true
' >/dev/null || { echo "Unexpected ZeroTier network or controller unavailable" >&2; exit 1; }

# The list contains revisions, not authorizations. Fetch each record, including
# IDs absent from Nix, so retired identities cannot silently remain authorized.
ids=$(controller_get /member | jq -er '
  if type == "object" and all(keys[]; test("^[a-f0-9]{10}$"))
  then keys[] else error("Invalid controller member list") end
')
# Finish every read before comparing. A failed final GET can otherwise leave
# a partial stream that happens to contain all expected authorized IDs.
records=$(
  while IFS= read -r id; do
    controller_get "/member/$id" | jq -ce --arg id "$id" --arg network "$network" '
      if .id == $id and .nwid == $network and (.authorized | type) == "boolean"
      then {id, authorized, name, ipAssignments, noAutoAssignIps, activeBridge}
      else error("Invalid controller member record") end
    ' || exit 1
  done <<< "$ids"
)
jq -esr --slurpfile manifest "$manifest" '
  def assignment: {name, activeBridge, noAutoAssignIps, ipAssignments: (.ipAssignments | sort)};
  $manifest[0].members as $want |
  (map(select(.authorized)) | INDEX(.id)) as $live |
  (($live | keys) - ($want | keys) | length) as $extra |
  (($want | keys) - ($live | keys) | length) as $missing |
  ([$want | keys[] | select($live[.] != null and
    (($want[.] | assignment) != ($live[.] | assignment)))] | length) as $changed |
  if $extra + $missing + $changed > 0 then
    error("ZeroTier members differ (extra=\($extra), missing=\($missing), changed=\($changed))")
  else
    "ZeroTier controller verified \($live | length) authorized members"
  end
' <<< "$records"

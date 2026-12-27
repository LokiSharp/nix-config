#!/usr/bin/env bash
# Validate public metadata only. Do not decrypt or log credential values.
set -euo pipefail
root=$1
fixture=$2
declarations=$3
policy="$root/.sops.yaml"
cloudflare=server/cloudflare-api-token.yaml
files=(server/wg-priv.yaml server/bird-bgp-password.yaml "$cloudflare")

# The archived token must stay off every host, including under a new secret name.
jq -e --arg path "/$cloudflare" '
  all(.[]; .secret != "cloudflare-api-token" and (.file | endswith($path) | not))
' "$declarations" >/dev/null || {
  echo "The Cloudflare API token must not be deployed to any host" >&2
  exit 1
}

if [[ ! -f $policy ]]; then
  # The public CI input contains the exact unencrypted placeholders.
  for file in "${files[@]}"; do
    cmp -s "$root/$file" "$fixture/$file" || {
      echo "Missing SOPS policy for $file" >&2
      exit 1
    }
  done
  exit 0
fi

operators=$(yq -o=json '[.keys[] | select(anchor == "LokiSharp" or anchor == "recovery_key")]' "$policy" |
  jq -ce 'unique | select(length == 2 and all(.[]; startswith("age1")))')
routing=$(yq -o=json '[.keys[] | select(anchor == "Vultr-JP")]' "$policy" |
  jq -ce --argjson operators "$operators" '. + $operators |
    unique | select(length == 3 and all(.[]; startswith("age1")))')
for file in "${files[@]}"; do
  if [[ $file == "$cloudflare" ]]; then
    allowed=$operators
  else
    allowed=$routing
  fi

  # SOPS uses the first matching creation rule. Check it independently of
  # the existing ciphertext to catch either side of an incomplete update.
  yq -o=json '.creation_rules' "$policy" |
    jq -e --arg file "$file" --argjson allowed "$allowed" '
      first(.[] | select(.path_regex as $pattern | $file | test($pattern))) |
      (.key_groups | length == 1) and
      (.key_groups[0] | keys == ["age"] and (.age | sort) == $allowed)
    ' >/dev/null || { echo "Unexpected SOPS creation rule for $file" >&2; exit 1; }

  yq -o=json '.sops' "$root/$file" |
    jq -e --argjson allowed "$allowed" '
      (.age | map(.recipient) | sort) == $allowed and
      ([.key_groups, .kms, .gcp_kms, .azure_kv, .hc_vault, .hckms, .pgp] | all(.[]; length == 0))
    ' >/dev/null || { echo "Unexpected SOPS recipients for $file" >&2; exit 1; }
done

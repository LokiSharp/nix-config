#!/usr/bin/env bash
# Validate public metadata only. Do not decrypt or log credential values.
set -euo pipefail
root=$1
fixture=$2
policy="$root/.sops.yaml"
files=(server/wg-priv.yaml server/bird-bgp-password.yaml)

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

allowed=$(yq -o=json '[.keys[] | select(anchor == "LokiSharp" or anchor == "recovery_key" or anchor == "Vultr-JP")]' "$policy" |
  jq -ce 'unique | select(length == 3 and all(.[]; startswith("age1")))')
for file in "${files[@]}"; do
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

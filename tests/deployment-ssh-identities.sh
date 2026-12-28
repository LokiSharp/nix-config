#!/usr/bin/env bash
set -euo pipefail
: "${client:?missing VM client configuration}" "${bootstrap:?missing bootstrap configuration}"

# Render the actual profile offline. Comparing every IdentityFile catches additive defaults.
check_identity() {
  local config=$1 host=$2 key=$3 output
  echo "Checking $host for $key"
  output=$(ssh -G -T -F "$config" "$host")
  grep -qx 'identitiesonly yes' <<<"$output"
  grep -qx 'forwardagent no' <<<"$output"
  if [[ $host == rescue-* ]]; then
    ! grep -q '^controlpath ' <<<"$output" || grep -qx 'controlpath none' <<<"$output"
  fi
  if [[ $(grep '^identityfile ' <<<"$output") != "identityfile ~/.ssh/$key" ]]; then
    echo "Unexpected SSH identity for $host" >&2
    return 1
  fi
  if [[ -n ${4:-} ]]; then
    grep -Fxq "hostname $4" <<<"$output"
    grep -Fxq "port $5" <<<"$output"
  fi
}

check_target() {
  local name=$1 target=$2 port=$3
  case "$name" in
    Server-NixOS|Test-NixOS|VM-NixOS)
      check_identity "$client" "$name" id_mldsa44_ed25519
      check_identity "$client" "${name,,}" id_mldsa44_ed25519
      check_identity "$client" "rescue-$name" id_ed25519
      check_identity "$client" "rescue-${name,,}" id_ed25519
      ;;
    *)
      check_identity "$client" "$target" id_mldsa44_ed25519_vps "$target" "$port"
      check_identity "$client" "$name" id_mldsa44_ed25519_vps "$target" "$port"
      check_identity "$client" "${name,,}" id_mldsa44_ed25519_vps "$target" "$port"
      check_identity "$client" "rescue-$name" id_ed25519_vps "$target" "$port"
      check_identity "$client" "rescue-${name,,}" id_ed25519_vps "$target" "$port"
      check_identity "$client" "rescue-$target" id_ed25519_vps "$target" "$port"
      check_identity "$bootstrap" "$target" id_ed25519
      ;;
  esac
}

for git_host in github.com gitlab.com bitbucket.org bitbucket.com; do
  check_identity "$client" "$git_host" id_ed25519
done

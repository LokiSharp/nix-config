# Feed the real SSH client's final argument to the generated login script.
# Stub the local services in the build sandbox, including the two boot files.
set -euo pipefail
export SSH_ORIGINAL_COMMAND="${!#}"
cat() {
  case "$1" in
    /run/booted-system/boot.json|/run/current-system/boot.json) printf '{}' ;;
    *) exit 1 ;;
  esac
}

exec() {
  case "$1" in
    uname) echo "$TEST_HOSTNAME" ;;
    readlink) echo /nix/store/fixture-kernel ;;
    systemctl)
      case "$3" in
        is-system-running) echo running ;;
        is-active)
          shift 4
          for _ in "$@"; do echo active; done
          ;;
        --no-legend) [[ $2 == --failed ]] ;;
        *) exit 1 ;;
      esac
      ;;
    dig) echo "slk.dn42." ;;
    curl) [[ $2 == -q && ${!#} == http://127.0.0.1:* ]] ;;
    /run/wrappers/bin/sudo)
      [[ $# == 5 && $2 == -n && $3 == /nix/store/*/bin/deployment-health-root && $5 == 15 ]]
      case "$4" in
        audit-status) printf 'lost 0\nbacklog 0\n' ;;
        bird-protocols) printf '%s\n' "$TEST_PROTOCOLS" ;;
        journal) echo '-- No entries --' ;;
        postgresql) echo 1 ;;
        zerotier-status) echo ONLINE ;;
        *) exit 1 ;;
      esac
      ;;
    *) exit 1 ;;
  esac
  exit 0
}

# shellcheck disable=SC1090
source "$TEST_SHELL" -c "$0"

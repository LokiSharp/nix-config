{ lib
, pkgs
, checks
, anycastDns
, rootActions
, helper
, sudo
}:
let
  # Match the existing utils.nu requests exactly so clients and hosts can be
  # upgraded independently. Execute only fixed programs with server-owned args.
  unitName = unit:
    if lib.any (suffix: lib.hasSuffix suffix unit) [ ".service" ".timer" ".socket" ".path" ".mount" ".target" ]
    then unit
    else "${unit}.service";
  units = map unitName (lib.sort builtins.lessThan checks.requiredUnits);
  urls = lib.unique (builtins.attrValues checks.httpProbes);
  bootProbe = ''hostname && uname -r && printf "[" && cat /run/booted-system/boot.json && printf "," && cat /run/current-system/boot.json && printf "]"'';
in
pkgs.writeShellApplication {
  name = "deployment-health-ssh";
  inheritPath = false;
  runtimeInputs = [ pkgs.coreutils pkgs.systemd ]
    ++ lib.optional anycastDns pkgs.dnsutils
    ++ lib.optional (urls != [ ]) pkgs.curl;
  text = ''
    reject() {
      echo "Only configured deployment health checks are permitted." >&2
      exit 126
    }

    [[ $# == 2 && $1 == -c && $2 == "$0" ]] || reject
    request="''${SSH_ORIGINAL_COMMAND-}"
    unset SSH_ORIGINAL_COMMAND
    export HOME=/var/empty
    cd /
    case "$request" in
      hostname) exec uname -n ;;
      ${lib.escapeShellArg bootProbe})
        uname -n
        uname -r
        printf '['
        cat /run/booted-system/boot.json
        printf ','
        cat /run/current-system/boot.json
        printf ']'
        exit 0
        ;;
      'readlink -f /run/current-system/sw/bin/deployment-health-root')
        printf '%s\n' ${lib.escapeShellArg helper}
        exit 0
        ;;
      'readlink -f /run/current-system/kernel') exec readlink -f /run/current-system/kernel ;;
      'readlink -f /run/booted-system/kernel') exec readlink -f /run/booted-system/kernel ;;
      'systemctl is-system-running') exec systemctl --no-pager is-system-running ;;
      'systemctl --failed --no-legend --no-pager') exec systemctl --failed --no-legend --no-pager ;;
      ${lib.optionalString (units != [ ]) ''
        ${lib.escapeShellArg "systemctl is-active ${lib.concatStringsSep " " units}"})
          exec systemctl --no-pager is-active -- ${lib.escapeShellArgs units}
          ;;
      ''}
      ${lib.optionalString anycastDns ''
        'dig +time=5 +tries=1 +short @127.0.0.1 slk.dn42 SOA')
          exec dig -r +time=5 +tries=1 +short @127.0.0.1 slk.dn42 SOA
          ;;
      ''}
      ${lib.concatMapStringsSep "\n" (url: ''
        ${lib.escapeShellArg "curl --fail --silent --show-error --max-time 8 ${url}"})
          exec curl -q --noproxy '*' --globoff --fail --silent --show-error --max-time 8 \
            --output /dev/null --url ${lib.escapeShellArg url}
          ;;
      '') urls}
    esac

    # Only the bounded log window varies. Never evaluate the request as code.
    minutes="''${request##* }"
    if ! [[ $minutes =~ ^[1-9][0-9]{0,3}$ ]] || (( minutes > 1440 )); then
      reject
    fi
    case "$request" in
      ${lib.concatMapStringsSep "\n" (action: ''
        "sudo -n ${helper} ${action} $minutes")
          exec ${sudo} -n ${helper} ${action} "$minutes"
          ;;
      '') rootActions}
      *) reject ;;
    esac
  '';
}

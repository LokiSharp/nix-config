# just is a command runner, Justfile is very similar to Makefile, but simpler.

# Use nushell for shell commands
# To usage this justfile, you need to enter a shell with just & nushell installed:
# 
#   nix shell nixpkgs#just nixpkgs#nushell
set shell := ["nu", "-c"]

utils_nu := absolute_path("utils.nu")
nix_system := arch() + "-" + if os() == "macos" { "darwin" } else { os() }

############################################################################
#
#  Common commands(suitable for all machines)
#
############################################################################

# List all the just commands
default:
    @just --list

# Enable the version-controlled pre-commit and pre-push hooks for this clone
[group('git')]
install-hooks:
  #!/usr/bin/env bash
  set -euo pipefail
  git config --local core.hooksPath .githooks
  echo "[PASS] Git hooks enabled from .githooks"

# List flake checks or build the named checks together, e.g. just check monitoring-rules
[group('nix')]
[positional-arguments]
check *names:
  #!/usr/bin/env nu
  def main [...names: string] {
    let checks = '.#checks.{{nix_system}}'
    if ($names | is-empty) {
      ^nix eval --raw $checks --apply 'attrs: builtins.concatStringsSep "\n" (builtins.attrNames attrs) + "\n"'
      return
    }
    let targets = ($names | each {|name| $"($checks).($name)" })
    ^nix build --no-link ...$targets
  }

# List evaluation tests or run only the named tests, e.g. just eval-test node-exporter-alerts
[group('nix')]
[positional-arguments]
eval-test *names:
  #!/usr/bin/env nu
  def main [...names: string] {
    let tests = '.#evalTestResults.{{nix_system}}'
    if ($names | is-empty) {
      ^nix eval --raw $tests --apply 'attrs: builtins.concatStringsSep "\n" (builtins.attrNames attrs) + "\n"'
      return
    }
    # Restrict names before embedding them in the Nix expression. Evaluate all selections in one process.
    let selected = ($names | each {|name|
      if $name !~ '^[a-zA-Z0-9_-]+$' { error make {msg: $"Invalid test name: ($name)"} }
      $name | to json --raw
    } | str join ' ')
    let run = 'tests: builtins.concatStringsSep "" (map (name:
      if tests.${name}.passed then "[PASS] ${name}\n" else throw "[FAIL] ${name}"
    ) [ ' + $selected + ' ])'
    ^nix eval --raw $tests --apply $run
  }

# Evaluate all flake outputs without building checks
[group('nix')]
flake-check:
  nix flake check --all-systems --no-build --show-trace

# Run all evaluation tests across all systems
[group('nix')]
test:
  #!/usr/bin/env bash
  set -euo pipefail

  report_stderr="$(mktemp)"
  result_stderr="$(mktemp)"
  trap 'rm -f "$report_stderr" "$result_stderr"' EXIT

  if ! nix --quiet eval .#evalTestReportText --raw --show-trace 2>"$report_stderr"; then
    cat "$report_stderr" >&2
    exit 1
  fi

  if ! result="$(nix --quiet eval .#evalTests --show-trace 2>"$result_stderr")"; then
    cat "$result_stderr" >&2
    exit 1
  fi
  if [ "$result" != "true" ]; then
    echo "Evaluation tests failed:"
    nix --quiet eval .#evalTestFailureText --raw --show-trace || true
    echo "Inspect details with:"
    echo "  nix eval .#evalTestResults --show-trace"
    exit 1
  fi

# Run post-deploy smoke checks on the current NixOS host
[linux]
[group('nix')]
smoke since="-5 minutes":
  #!/usr/bin/env nu
  use {{utils_nu}} *;
  nixos-smoke --since "{{since}}"

# Check public TCP exposure for public NixOS hosts
[linux]
[group('nix')]
public-exposure:
  #!/usr/bin/env nu
  use {{utils_nu}} *;
  public-exposure

# Load daily SSH keys for eight hours. Use vps-ed25519 for the VPS fallback or all for all four.
[group('deployment')]
[positional-arguments]
ssh-add group="daily":
  #!/usr/bin/env bash
  set -euo pipefail
  git_key=nixos-bootstrap/id_ed25519.pub
  home_key=vars/ssh/id_mldsa44_ed25519.pub
  vps_key=vars/ssh/id_mldsa44_ed25519_vps.pub
  vps_ed25519=vars/ssh/id_ed25519_vps.pub
  case "$1" in
    daily) keys=("$home_key" "$vps_key" "$git_key") ;;
    all) keys=("$home_key" "$vps_key" "$git_key" "$vps_ed25519") ;;
    git) keys=("$git_key") ;;
    home) keys=("$home_key") ;;
    vps) keys=("$vps_key") ;;
    vps-ed25519) keys=("$vps_ed25519") ;;
    *) echo "Usage: just ssh-add [daily|all|home|vps|vps-ed25519|git]" >&2; exit 2 ;;
  esac
  ssh-add -l >/dev/null || [[ $? == 1 ]]
  missing=()
  for public in "${keys[@]}"; do
    if ! ssh-add -T "$public" 2>/dev/null; then
      private="$HOME/.ssh/$(basename "$public" .pub)"
      [[ -r "$private" ]] || { echo "Missing $private" >&2; exit 1; }
      missing+=("$private")
    fi
  done
  if (( ${#missing[@]} )); then
    ssh-add -t 8h "${missing[@]}"
    ssh-add -T "${keys[@]}"
  fi
  echo "[PASS] SSH identities ready ($1)"

# First deployment to one verified VPS running the bootstrap image.
[linux]
[group('deployment')]
[positional-arguments]
deploy-bootstrap host:
  #!/usr/bin/env nu
  use {{utils_nu}} *
  def main [host: string] {
    deployment-tag $host --bootstrap-config ('nixos-bootstrap/ssh_config' | path expand)
  }

# Run configuration-derived health checks over all nodes or selected node names
# Usage: just deploy-health Test-NixOS Server-NixOS
[linux]
[group('deployment')]
deploy-health *hosts:
  #!/usr/bin/env nu
  use {{utils_nu}} *;
  deployment-health {{hosts}}

# Compare active SLK-NET authorizations with the controller's deployed manifest
[linux]
[group('deployment')]
zerotier-members:
  #!/usr/bin/env nu
  source {{utils_nu}}
  let host = (deployment-inventory | where name == "OVH-CA-EAST-BHS" | first)
  let helper = (ssh-command $host "readlink -f /run/current-system/sw/bin/deployment-health-root")
  let path = ($helper.stdout | str trim)
  if $helper.exit_code != 0 or $path !~ '^/nix/store/[a-z0-9]+-deployment-health-root/bin/deployment-health-root$' {
    error make {msg: $"Cannot locate the controller health probe. ($helper.stderr)"}
  }
  let result = (root-health-command $host $path "zerotier-status" 15)
  if $result.exit_code != 0 or $result.stdout !~ 'ZeroTier controller verified [0-9]+ authorized members' {
    error make {msg: $"Controller membership check failed or unavailable. ($result.stderr)"}
  }
  print ($result.stdout | str trim)

# Verify the home SSH firewall's VPS addresses against the local Tailscale view
[linux]
[group('deployment')]
tailscale-ssh-sources:
  #!/usr/bin/env nu
  let select = 'hosts: builtins.mapAttrs (_: h: if h.kind == "vps" && h.features.tailscale then h.networks.tailscale else null) hosts'
  let sources = (^nix eval --json .#deploymentHostMetadata --apply $select | from json | transpose name ips | where ips != null)
  let status = (^tailscale status --json | from json)
  if $status.BackendState != "Running" or ($sources | is-empty) {
    error make {msg: "Tailscale is not running or the VPS address inventory is empty"}
  }
  let nodes = ($status.Peer | values | append $status.Self)
  for source in $sources {
    let peers = ($nodes | where {|peer| ($peer.HostName | str lowercase) == ($source.name | str lowercase) })
    if ($peers | length) != 1 or ($peers.0.TailscaleIPs | sort) != ([$source.ips.IPv4 $source.ips.IPv6] | sort) {
      error make {msg: $"($source.name): missing or ambiguous peer, or changed Tailscale addresses. Verify the device before updating host.nix."}
    }
  }
  print $"[PASS] Verified Tailscale SSH sources for ($sources | length) VPS hosts"

# Preview reboot requirements without applying changes (all nodes or selected names)
[linux]
[group('deployment')]
[positional-arguments]
deploy-plan *hosts:
  #!/usr/bin/env nu
  use {{utils_nu}} *;
  def main [...hosts: string] { deployment-plan ...$hosts }

# Check the flake, deploy Test-NixOS, and stop if its canary checks fail
[linux]
[group('deployment')]
deploy-test parallel="2":
  #!/usr/bin/env nu
  use {{utils_nu}} *;
  deployment-test --parallel {{parallel}}

# Check the flake, deploy and verify Test-NixOS, then deploy and verify every other node
[linux]
[group('deployment')]
deploy-all parallel="2":
  #!/usr/bin/env nu
  use {{utils_nu}} *;
  deployment-rollout --parallel {{parallel}}

# Update all the flake inputs
[group('nix')]
up:
  nix flake update

# Update specific input
# Usage: just upp nixpkgs
[group('nix')]
upp input:
  nix flake update {{input}}

# List all generations of the system profile
[group('nix')]
history:
  nix profile history --profile /nix/var/nix/profiles/system

# Open a nix shell with the flake
[group('nix')]
repl:
  nix repl -f flake:nixpkgs

# remove all generations older than 7 days
# on darwin, you may need to switch to root user to run this command
[group('nix')]
clean:
  sudo nix profile wipe-history --profile /nix/var/nix/profiles/system  --older-than 7d

# Garbage collect all unused nix store entries
[group('nix')]
gc:
  # garbage collect all unused nix store entries(system-wide)
  sudo nix-collect-garbage --delete-older-than 7d
  # garbage collect all unused nix store entries(for the user - home-manager)
  # https://github.com/NixOS/nix/issues/8508
  nix-collect-garbage --delete-older-than 7d

# Enter a shell session which has all the necessary tools for this flake
[linux]
[group('nix')]
shell:
  nix shell nixpkgs#git nixpkgs#neovim nixpkgs#colmena

[group('nix')]
fmt:
  # format the nix files in this repo
  nix fmt

# Show all the auto gc roots in the nix store
[group('nix')]
gcroot:
  ls -al /nix/var/nix/gcroots/auto/

# Verify all the store entries
# Nix Store can contains corrupted entries if the nix store object has been modified unexpectedly.
# This command will verify all the store entries,
# and we need to fix the corrupted entries manually via `sudo nix store delete <store-path-1> <store-path-2> ...`
[group('nix')]
verify-store:
  nix store verify --all

# Repair Nix Store Objects
[group('nix')]
repair-store *paths:
  nix store repair {{paths}}

############################################################################
#
#  Darwin related commands, harmonica is my macbook pro's hostname
#
############################################################################

[macos]
[group('desktop')]
darwin-set-proxy:
  sudo python3 scripts/darwin_set_proxy.py
  sleep 1sec

[macos]
[group('desktop')]
darwin-rollback:
  #!/usr/bin/env nu
  use {{utils_nu}} *;
  darwin-rollback

# Update Homebrew formulae and casks manually
[macos]
[group('desktop')]
brew-upgrade:
  #!/usr/bin/env bash
  set -euo pipefail

  brew_without_git_mirror=(
    env
    -u HOMEBREW_BREW_GIT_REMOTE
    -u HOMEBREW_CORE_GIT_REMOTE
    brew
  )

  "${brew_without_git_mirror[@]}" update
  HOMEBREW_NO_UPGRADE_AUTO_UPDATES_CASKS=1 "${brew_without_git_mirror[@]}" upgrade --formula
  "${brew_without_git_mirror[@]}" upgrade --cask
  "${brew_without_git_mirror[@]}" cleanup

# Clean Homebrew caches and stale downloads
[macos]
[group('desktop')]
brew-cleanup:
  brew cleanup

# Uninstall and zap specific Homebrew casks
[macos]
[group('desktop')]
brew-zap *casks:
  brew uninstall --cask --zap {{casks}}

# Deploy to MacbookAir(macOS host)
[macos]
[group('desktop')]
MacbookAir mode="default":
  #!/usr/bin/env nu
  use {{utils_nu}} *;
  darwin-build "MacbookAir" {{mode}};
  darwin-switch "MacbookAir" {{mode}}

# Reset launchpad to force it to reindex Applications
[macos]
[group('desktop')]
reset-launchpad:
  defaults write com.apple.dock ResetLaunchPad -bool true
  killall Dock

############################################################################
#
# Commands for other Virtual Machines
#
############################################################################

[linux]
[group('homelab')]
VM-NixOS:
  use {{utils_nu}} *; deployment-tag 'VM-NixOS'

[linux]
[group('homelab')]
VM-NixOS-local mode="default":
  #!/usr/bin/env nu
  use {{utils_nu}} *; 
  nixos-switch VM-NixOS {{mode}}

[linux]
[group('homelab')]
Server-NixOS:
  use {{utils_nu}} *; deployment-tag 'Server-NixOS'

[linux]
[group('homelab')]
Server-NixOS-local mode="default":
  #!/usr/bin/env nu
  use {{utils_nu}} *; 
  nixos-switch Server-NixOS {{mode}}

[linux]
[group('homelab')]
Test-NixOS:
  use {{utils_nu}} *; deployment-tag 'Test-NixOS'

[linux]
[group('homelab')]
Test-NixOS-local mode="default":
  #!/usr/bin/env nu
  use {{utils_nu}} *; 
  nixos-switch Test-NixOS {{mode}}

############################################################################
#
# Commands for Virtual Private Server
#
############################################################################

[linux]
[group('vps')]
NodeSet-DN42:
  use {{utils_nu}} *; deployment-tag 'net:dn42'

[linux]
[group('vps')]
NodeSet-LOKI-NET:
  use {{utils_nu}} *; deployment-tag 'net:loki-net'

[linux]
[group('vps')]
RackNerd-US-NY:
  use {{utils_nu}} *; deployment-tag 'RackNerd-US-NY'

[linux]
[group('vps')]
RackNerd-US-NY-local mode="default":
  #!/usr/bin/env nu
  use {{utils_nu}} *; 
  nixos-switch RackNerd-US-NY {{mode}}

[linux]
[group('vps')]
RackNerd-US-SJ:
  use {{utils_nu}} *; deployment-tag 'RackNerd-US-SJ'

[linux]
[group('vps')]
RackNerd-US-SJ-local mode="default":
  #!/usr/bin/env nu
  use {{utils_nu}} *; 
  nixos-switch RackNerd-US-SJ {{mode}}

[linux]
[group('vps')]
Vultr-JP:
  use {{utils_nu}} *; deployment-tag 'Vultr-JP'

[linux]
[group('vps')]
Vultr-JP-local mode="default":
  #!/usr/bin/env nu
  use {{utils_nu}} *; 
  nixos-switch Vultr-JP {{mode}}

[linux]
[group('vps')]
Lycheen-US-SLC:
  use {{utils_nu}} *; deployment-tag 'Lycheen-US-SLC'

[linux]
[group('vps')]
Lycheen-US-SLC-local mode="default":
  #!/usr/bin/env nu
  use {{utils_nu}} *; 
  nixos-switch Lycheen-US-SLC {{mode}}

[linux]
[group('vps')]
MoeDove-TPE:
  use {{utils_nu}} *; deployment-tag 'MoeDove-TPE'

[linux]
[group('vps')]
MoeDove-TPE-local mode="default":
  #!/usr/bin/env nu
  use {{utils_nu}} *; 
  nixos-switch MoeDove-TPE {{mode}}
  
[linux]
[group('vps')]
OVH-CA-EAST-BHS:
  use {{utils_nu}} *; deployment-tag 'OVH-CA-EAST-BHS'

[linux]
[group('vps')]
OVH-CA-EAST-BHS-local mode="default":
  #!/usr/bin/env nu
  use {{utils_nu}} *; 
  nixos-switch OVH-CA-EAST-BHS {{mode}}

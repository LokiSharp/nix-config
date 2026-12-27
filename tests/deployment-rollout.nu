source ../utils.nu

def assert [condition: bool, message: string]: nothing -> nothing {
    if not $condition {
        error make {msg: $message}
    }
}

def host-names [hosts: list<record<name: string>>]: nothing -> list<string> {
    $hosts | get name
}

def record-event [
    log: path
    kind: string
    hosts: list<record<name: string>>
    detail: oneof<int, string>
]: nothing -> nothing {
    let event = {
        kind: $kind
        hosts: (host-names $hosts)
        detail: $detail
    }
    $"($event | to json --raw)\n" | save --append $log
}

def read-events [
    log: path
]: nothing -> list<record<kind: string, hosts: list<string>, detail: oneof<int, string>>> {
    open $log | lines | each {|line| $line | from json }
}

def new-log []: nothing -> string {
    let log = (mktemp)
    "" | save --force $log
    $log
}

let inventory = [
    {name: Test-NixOS}
    {name: Server-NixOS}
    {name: VM-NixOS}
]
let parallel = 3
let since = "-20 minutes"

let success_log = (new-log)
let success = (deployment-rollout-with $inventory $parallel $since {|hosts, limit|
    record-event $success_log apply $hosts $limit
    0
} {|_, selected, health_since|
    record-event $success_log health $selected $health_since
    0
})
assert ($success == 0) "successful rollout returned a failure"
assert ((read-events $success_log) == [
    {kind: apply, hosts: [Test-NixOS], detail: 3}
    {kind: health, hosts: [Test-NixOS], detail: "-20 minutes"}
    {kind: apply, hosts: [Server-NixOS, VM-NixOS], detail: 3}
    {kind: health, hosts: [Test-NixOS, Server-NixOS, VM-NixOS], detail: "-20 minutes"}
]) "successful rollout did not preserve canary-first ordering"

let canary_deploy_log = (new-log)
let canary_deploy_failure = (deployment-rollout-with $inventory $parallel $since {|hosts, limit|
    record-event $canary_deploy_log apply $hosts $limit
    23
} {|_, selected, health_since|
    record-event $canary_deploy_log health $selected $health_since
    0
})
assert ($canary_deploy_failure == 23) "canary deployment exit code was not preserved"
assert ((read-events $canary_deploy_log) == [
    {kind: apply, hosts: [Test-NixOS], detail: 3}
]) "canary deployment failure did not stop the rollout"

let canary_health_log = (new-log)
let canary_health_failure = (deployment-rollout-with $inventory $parallel $since {|hosts, limit|
    record-event $canary_health_log apply $hosts $limit
    0
} {|_, selected, health_since|
    record-event $canary_health_log health $selected $health_since
    2
})
assert ($canary_health_failure == 1) "canary health failure did not fail the rollout"
assert ((read-events $canary_health_log) == [
    {kind: apply, hosts: [Test-NixOS], detail: 3}
    {kind: health, hosts: [Test-NixOS], detail: "-20 minutes"}
]) "canary health failure did not stop before remaining hosts"

let remaining_deploy_log = (new-log)
let remaining_deploy_failure = (deployment-rollout-with $inventory $parallel $since {|hosts, limit|
    record-event $remaining_deploy_log apply $hosts $limit
    if (host-names $hosts) == [Test-NixOS] { 0 } else { 42 }
} {|_, selected, health_since|
    record-event $remaining_deploy_log health $selected $health_since
    0
})
assert ($remaining_deploy_failure == 42) "remaining deployment exit code was not preserved"
assert ((read-events $remaining_deploy_log) == [
    {kind: apply, hosts: [Test-NixOS], detail: 3}
    {kind: health, hosts: [Test-NixOS], detail: "-20 minutes"}
    {kind: apply, hosts: [Server-NixOS, VM-NixOS], detail: 3}
]) "remaining deployment failure did not stop before final health checks"

let final_health_log = (new-log)
let final_health_failure = (deployment-rollout-with $inventory $parallel $since {|hosts, limit|
    record-event $final_health_log apply $hosts $limit
    0
} {|_, selected, health_since|
    record-event $final_health_log health $selected $health_since
    if (host-names $selected) == [Test-NixOS] { 0 } else { 3 }
})
assert ($final_health_failure == 1) "final health failure did not fail the rollout"
assert ((read-events $final_health_log) == [
    {kind: apply, hosts: [Test-NixOS], detail: 3}
    {kind: health, hosts: [Test-NixOS], detail: "-20 minutes"}
    {kind: apply, hosts: [Server-NixOS, VM-NixOS], detail: 3}
    {kind: health, hosts: [Test-NixOS, Server-NixOS, VM-NixOS], detail: "-20 minutes"}
]) "final health failure changed the rollout ordering"

assert (
    (apply-colmena-hosts [] $parallel) == 0
) "an empty host list did not return without invoking Colmena"

# systemctl is-active exits successfully when just one unit is active.
let units = [sshd.service deployment-state-metrics.timer]
let mixed = (unit-problems $units "active\ninactive\n")
assert ($mixed == ["deployment-state-metrics.timer: inactive"]) "inactive timer was not identified"
assert ((unit-problems $units "active\nactive\n") | is-empty) "healthy units rejected"
for output in ["" "active\n" "active\nactive\nactive\n" "failed\nactive\n" "active\nunknown\n"] {
    assert (not (unit-problems $units $output | is-empty)) "invalid unit states accepted"
}

let protocols = [ibgp_loki_net_vultr_jp_v6 slk_ospf_v4 slk_ospf_v6]
let header = "BIRD ready.\nName Proto Table State Since Info"
let bgp = "ibgp_loki_net_vultr_jp_v6 BGP --- up 2026-12-14 12:00:00 Established"
let v4 = "slk_ospf_v4 OSPF master4 up 2026-12-14 12:00:00 Running"
let v6 = "slk_ospf_v6 OSPF master6 up 12:00:00 Running"
let healthy = ([$header $v6 $bgp $v4 "external BGP --- down 12:00:00 Idle"] | str join "\n")
assert ((bird-problems $protocols $healthy) == {errors: [], warnings: []}) "healthy internal protocols rejected"
let idle = ($healthy | str replace "up 2026-12-14 12:00:00 Established" "start 2026-12-14 12:00:00 Idle")
let check = (bird-problems $protocols $idle)
assert ($check.errors | is-empty) "idle iBGP blocked deployment"
assert (($check.warnings | length) == 1 and ($check.warnings.0 | str contains "Idle")) "missing iBGP warning"
for output in [
    ""
    $header
    ([$v4 $v6] | str join "\n")
    ([$bgp $v4] | str join "\n")
    ($idle | str replace "Running" "Waiting")
    ([$healthy $bgp] | str join "\n")
    ($healthy | str replace "BGP" "OSPF")
    ($healthy | str replace "Running" "NotRunning")
    ($healthy | str replace "vultr_jp" "other")
] {
    assert (not ((bird-problems $protocols $output).errors | is-empty)) "missing or unhealthy BIRD protocols accepted"
}
assert (not ((bird-problems [] $healthy).errors | is-empty)) "empty BIRD inventory accepted"

# A new system closure alone never implies a reboot. Use separate bootspecs
# for what actually booted, what was deployed and what will be deployed.
def boot-response [booted: record, active: record]: nothing -> record {
    let specs = ([$booted $active] | each {|spec| {"org.nixos.bootspec.v1": $spec} } | to json)
    {stdout: $"Test-NixOS\n6.18.66\n($specs)", stderr: "", exit_code: 0}
}

let original = {
    kernel: "/nix/store/old-linux/bzImage"
    kernelParams: ["audit=1" "root=fstab"]
    initrd: "/nix/store/old-initrd/initrd"
}
let baseline = {name: Test-NixOS, boot: ($original | insert version "6.18.66")}
let response = (boot-response $original ($original | insert toplevel "/nix/store/updated-userspace"))
let same = (reboot-impact $baseline $response)
assert ($same.reasons | is-empty) "userspace-only change requires reboot"
let never_prompt = {|| error make {msg: "unexpected confirmation"} }
assert (approve-reboot-plan [$same] $never_prompt) "unchanged system blocked"

let upgrade = ($baseline | update boot.version "6.18.70" | update boot.kernel "/nix/store/new-linux/bzImage" | update boot.initrd "/nix/store/new-initrd/initrd")
let new = (reboot-impact $upgrade $response)
assert ($new.reasons == ["内核版本" "initrd"] and not $new.pending) "missed new kernel and initrd"
assert (not (approve-reboot-plan [$same $new] {|| false })) "declined upgrade was approved"
assert (approve-reboot-plan [$new] {|| true }) "confirmed upgrade was blocked"

let scheduled = (boot-response $original $upgrade.boot)
let pending = (reboot-impact $upgrade $scheduled)
assert ($pending.pending and $pending.reasons == $new.reasons) "pending reboot presented as new"
assert (approve-reboot-plan [$pending] $never_prompt) "existing pending reboot blocked unrelated rollout"
assert ((reboot-impact $baseline $scheduled).reasons | is-empty) "rollback to running kernel requires reboot"

for change in [
    {field: kernel, value: "/nix/store/rebuilt-linux/bzImage", reason: "同版本内核构建"}
    {field: kernelParams, value: ["root=fstab" "audit=1"], reason: "内核启动参数"}
    {field: initrd, value: "/nix/store/new-initrd/initrd", reason: "initrd"}
] {
    let host = ($baseline | update boot ($baseline.boot | update $change.field $change.value))
    assert ((reboot-impact $host $response).reasons == [$change.reason]) $"missed ($change.field) change"
}

for bad in [
    {exit_code: 255, stdout: "", stderr: "SSH unavailable"}
    ($response | update stdout "Test-NixOS\n6.18.66\ninvalid")
    ($response | update stdout { str replace "Test-NixOS" "Other" })
    (boot-response ($original | reject initrd) $original)
    (boot-response $original ($original | update kernelParams null))
] {
    let results = (reboot-plan [$baseline] {|_, _| $bad })
    assert (($results | length) == 1 and ($results.0.problem? != null)) "failed probe omitted from plan"
    assert (not (approve-reboot-plan [$new $results.0] $never_prompt)) "failed probe allowed deployment"
}

# The image hostname and Ed25519 profile are accepted only for a single explicit VPS.
let fleet = [
    {name: Test-NixOS, tags: [Test-NixOS kind:test]}
    {name: Example, tags: [Example kind:vps demo]}
    {name: Other, tags: [Other kind:vps]}
]
let image = (direct-targets $fleet Example --bootstrap)
assert (($image | length) == 1 and $image.0.name == "Example" and $image.0.expectedName == "bootstrap") "wrong bootstrap target"
for tag in [Test-NixOS kind:vps demo unknown] {
    let accepted = (try { direct-targets $fleet $tag --bootstrap | ignore; true } catch { false })
    assert (not $accepted) $"bootstrap accepted ($tag)"
}
let production = (direct-targets $fleet kind:vps)
assert (($production | length) == 2 and $production.0.expectedName? == null) "ordinary selection changed"
let image_host = ($image.0 | insert boot $baseline.boot)
let image_probe = ($response | update stdout { str replace "Test-NixOS" "bootstrap" })
assert ((reboot-impact $image_host $image_probe).name == "Example") "lost final host name during bootstrap"
let live_probe = ($response | update stdout { str replace "Test-NixOS" "Example" })
let wrong = (reboot-plan [$image_host] {|_, _| $live_probe })
assert ($wrong.0.problem? != null) "bootstrap accepted an already deployed node"
let ordinary = (reboot-plan [$baseline] {|_, _| $image_probe })
assert ($ordinary.0.problem? != null) "ordinary deployment accepted bootstrap hostname"

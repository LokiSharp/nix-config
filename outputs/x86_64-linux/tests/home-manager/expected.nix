{ myvars
, lib
,
}:
let
  inherit (myvars) username;
  hosts = [
    "VM-NixOS"
  ];
in
lib.genAttrs hosts (_: {
  homeDirectory = "/home/${username}";
  stableAgentFallbacks = true;
  sessionPath = map (dir: "/home/${username}/${dir}") [
    ".local/lib/fhs-bin"
    ".grok/bin"
    ".agy/bin"
    ".codex/bin"
    ".opencode/bin"
    ".pi/agent/bin"
    ".local/share/claude/bin"
    ".local/bin"
  ];
})

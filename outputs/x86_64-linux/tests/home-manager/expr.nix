{ myvars
, lib
, outputs
, genSpecialArgs
, system
}:
let
  inherit (myvars) username;
  inherit (genSpecialArgs system) pkgs-stable;
  hosts = [
    "VM-NixOS"
  ];
in
lib.genAttrs
  hosts
  (
    name:
    let
      user = outputs.nixosConfigurations.${name}.config.home-manager.users.${username};
    in
    {
      inherit (user.home) homeDirectory;
      stableAgentFallbacks = lib.all (pkg: builtins.elem pkgs-stable.${pkg} user.home.packages) [
        "antigravity-cli"
        "claude-code"
        "codex"
        "grok-build"
        "opencode"
        "pi-coding-agent"
      ];
      inherit (user.home) sessionPath;
    }
  )

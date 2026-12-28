{ lib
, myvars
, outputs
, ...
}:

lib.genAttrs (builtins.attrNames outputs.nixosConfigurations) (
  name:
  let
    config = outputs.nixosConfigurations.${name}.config;
    user = config.users.users.${myvars.healthcheckUsername};
    rootKeys = config.users.users.root.openssh.authorizedKeys.keys;
    dailyKeys = config.users.users.${myvars.username}.openssh.authorizedKeys.keys;
    adminKeys = rootKeys ++ dailyKeys;
    inherit (myvars.ssh) git home vps vpsEd25519;
    expectedKeys = if builtins.hasAttr name myvars.networking.hostsAddr then [ git home ] else [ vps vpsEd25519 ];
    extraKeys = lib.subtractLists expectedKeys dailyKeys;
    clientKey = config.sops.secrets.healthcheck-ssh or null;
    healthcheckRules = lib.filter
      (
        rule: builtins.elem myvars.healthcheckUsername rule.users
      )
      config.security.sudo.extraRules;
    healthcheckCommands = lib.concatMap (rule: rule.commands) healthcheckRules;
    healthcheckCondition = "!${myvars.healthcheckUsername}";
    nixosActivationConditions = config.systemd.user.services.nixos-activation.unitConfig.ConditionUser;
    vscodeConditions = config.systemd.user.services.auto-fix-vscode-server.unitConfig.ConditionUser;
  in
  {
    distinctKeys = builtins.length
      (lib.unique (map
        (key: builtins.elemAt (lib.splitString " " key) 1)
        [ git home vps vpsEd25519 ])) == 4;
    adminKeyTypes = lib.count (lib.hasPrefix "ssh-ed25519 ") rootKeys == 1
      && lib.count (lib.hasPrefix "ssh-mldsa44-ed25519 ") rootKeys == 1;
    datedAdminKeys = lib.all (key: builtins.match ".*-[0-9]{2}(0[1-9]|1[0-2])" key != null) rootKeys;
    rootUsesOnlyAdminKeys = rootKeys == expectedKeys;
    dailyUserKeys = lib.all (key: builtins.elem key dailyKeys) expectedKeys
      && (if name == "VM-NixOS" then
      builtins.length extraKeys == 1 && lib.hasSuffix " herdr-mobile" (builtins.head extraKeys)
    else extraKeys == [ ]);
    dedicatedKeys = user.openssh.authorizedKeys.keys == myvars.healthcheck.authorizedKeys
      && lib.all
      (key:
        let blob = builtins.elemAt (lib.splitString " " key) 2;
        in lib.hasPrefix "restrict ssh-ed25519 " key && lib.all (admin: !(lib.hasInfix blob admin)) adminKeys)
      user.openssh.authorizedKeys.keys;
    clientIdentity =
      if name == "VM-NixOS" then
        clientKey.owner == myvars.username && clientKey.mode == "0400"
        && lib.hasSuffix "/healthcheck/${myvars.healthcheck.active.${name}}.yaml" (toString clientKey.sopsFile)
      else clientKey == null;
    normalUser = user.isNormalUser;
    noExtraGroups = user.extraGroups == [ ];
    keyOnlyLogin = user.openssh.authorizedKeys.keys != [ ];
    dedicatedShell =
      lib.hasSuffix "/bin/deployment-health-ssh" (toString user.shell)
      && builtins.elem "ForceCommand ${toString user.shell}"
        (map lib.trim (lib.splitString "\n" config.services.openssh.extraConfig));
    notNixTrusted = !builtins.elem myvars.healthcheckUsername config.nix.settings.trusted-users;
    rootOnlyNixTrust = config.nix.settings.trusted-users == [ "root" ];
    oneSudoCommand = builtins.length healthcheckCommands == 1
      && lib.all (rule: rule.runAs == "root") healthcheckRules;
    helperOnly = lib.all
      (
        command:
        command.command != "ALL"
        && lib.hasSuffix "/bin/deployment-health-root" command.command
        && command.options == [ "NOPASSWD" "NOSETENV" ]
      )
      healthcheckCommands;
    skipsUserActivation = builtins.elem healthcheckCondition (lib.toList nixosActivationConditions);
    skipsVscodeWatcher = builtins.elem healthcheckCondition (lib.toList vscodeConditions);
  }
)

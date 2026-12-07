{ outputs, ... }:
let
  templates = outputs.nixosConfigurations.Server-NixOS.config.sops.templates;
in
{
  grafana = builtins.elem "grafana.service" templates."grafana-env".restartUnits;
}

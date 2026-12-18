{ config, lib, pkgs, ... }:

let
  cfg = config.modules.development.terraform;
in
{
  options.modules.development.terraform.enable = lib.mkEnableOption "Terraform";

  config = lib.mkIf cfg.enable {
    environment.systemPackages = with pkgs; [
      terraform
    ];
  };
}

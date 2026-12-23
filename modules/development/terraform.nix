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

    environment.etc."zsh/terraform-completion.zsh".text = ''
      if (( $+commands[terraform] )); then
        autoload -U +X bashcompinit && bashcompinit
        complete -o nospace -C terraform terraform
      fi
    '';
  };
}

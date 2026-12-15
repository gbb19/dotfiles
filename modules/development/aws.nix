{ config, lib, pkgs, ... }:

let
  cfg = config.modules.development.aws;
in
{
  options.modules.development.aws.enable = lib.mkEnableOption "AWS CLI and AWS SAM CLI";

  config = lib.mkIf cfg.enable {
    environment.systemPackages = with pkgs; [
      awscli2
      aws-sam-cli
    ];
  };
}

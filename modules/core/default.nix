{ pkgs, ... }:

{
  imports = [
    ../containers/podman.nix
    ../development/aws.nix
    ../development/terraform.nix
    ../services/tailscale.nix
  ];

  nixpkgs.config.allowUnfree = true;

  time.timeZone = "Asia/Bangkok";
  i18n.defaultLocale = "en_US.UTF-8";

  boot.loader.systemd-boot.enable = true;
  boot.loader.efi.canTouchEfiVariables = true;

  networking.networkmanager.enable = true;

  programs.zsh.enable = true;
  programs.nix-ld.enable = true;

  environment.systemPackages = with pkgs; [
    git
    curl
    wget
    vim
    tmux
    htop
    bubblewrap
  ];

  fonts.packages = with pkgs; [
    nerd-fonts.meslo-lg
  ];
}

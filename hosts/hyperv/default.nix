{ config, pkgs, ... }:

{
  networking.hostName = "nixos";

  modules.development.aws.enable = true;
  modules.development.terraform.enable = true;

  # Nix Settings & Storage Optimization
  nix.settings.experimental-features = [ "nix-command" "flakes" ];
  nix.optimise.automatic = true;
  nix.gc = {
    automatic = true;
    dates = "weekly";
    options = "--delete-older-than 7d";
  };

  users.users.onez = {
    isNormalUser = true;
    shell = pkgs.zsh;
    extraGroups = [ "wheel" "networkmanager" "podman" ];
  };

  users.users.root.hashedPassword = "!";

  # SSH
  services.openssh = {
    enable = true;
    settings = {
      PasswordAuthentication = false;
      KbdInteractiveAuthentication = false;
      PermitRootLogin = "no";
    };
  };

  system.stateVersion = "26.05";
}

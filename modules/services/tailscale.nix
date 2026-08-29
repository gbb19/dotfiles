{ config, pkgs, ... }:

{
  # Enable Tailscale Service
  services.tailscale = {
    enable = true;
    useRoutingFeatures = "client";
  };

  # Firewall configuration for Tailscale Direct P2P & Subnet routing
  networking.firewall = {
    enable = true;
    trustedInterfaces = [ "tailscale0" ];
    allowedUDPPorts = [ config.services.tailscale.port ];
    checkReversePath = "loose";
  };

  # Enable systemd-resolved for MagicDNS / Split-DNS support
  services.resolved.enable = true;
}

{ pkgs, ... }:

{
  # Podman and Container Virtualization
  virtualisation = {
    containers = {
      enable = true;
      registries.settings = {
        unqualified-search-registries = [
          "docker.io"
          "quay.io"
          "ghcr.io"
        ];
      };
    };
    podman = {
      enable = true;
      dockerCompat = true;         # Alias 'docker' to 'podman'
      dockerSocket.enable = true;   # Emulate /var/run/docker.sock for devcontainers/compose
      defaultNetwork.settings.dns_enabled = true; # Container DNS resolution (netavark/aardvark-dns)
      autoPrune = {
        enable = true;
        dates = "weekly";
      };
    };
  };

  # Useful container tools
  environment.systemPackages = with pkgs; [
    podman-compose
    podman-tui
    dive
  ];
}

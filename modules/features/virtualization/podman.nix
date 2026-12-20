{
  nixfiles.features.podman.nixos =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    {
      users.groups.podman.members = lib.mkAfter config.users.groups.wheel.members;
      virtualisation.containers = {
        enable = true;
        registries.settings.unqualified-search-registries = [
          "docker.io"
          "ghcr.io"
          "quay.io"
        ];
      };
      virtualisation.podman = {
        enable = true;
        defaultNetwork.settings.dns_enabled = true;
      };
      environment.systemPackages = [
        pkgs.dive
        pkgs.podman-tui
      ];
    };
}

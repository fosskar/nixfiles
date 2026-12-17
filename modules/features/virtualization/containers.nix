{
  nixfiles.features.podman.nixos = _: {
    virtualisation.containers = {
      enable = true;
      registries.settings.unqualified-search-registries = [
        "docker.io"
        "ghcr.io"
        "quay.io"
      ];
    };
  };
}

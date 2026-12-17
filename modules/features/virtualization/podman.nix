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

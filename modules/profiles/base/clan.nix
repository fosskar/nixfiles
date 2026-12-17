{
  nixfiles.profiles.base.nixos =
    {
      config,
      lib,
      options,
      ...
    }:
    {
      config = lib.optionalAttrs (options ? clan) {
        clan.core.settings.machine-id.enable = true;

        # avoid store symlink for /etc/machine-id (breaks nix-optimise EXDEV: https://git.clan.lol/clan/clan-core/issues/7556)
        environment.etc.machine-id =
          if config.system.etc.overlay.enable then { mode = "0444"; } else { enable = lib.mkForce false; };
      };
    };
}

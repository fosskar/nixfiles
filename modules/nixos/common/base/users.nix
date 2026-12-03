{
  flake.modules.nixos.base =
    {
      config,
      lib,
      options,
      ...
    }:
    {
      config = {
        # preservation module forces this true on its hosts (mutableUsers=false
        # deadlocks userborn under the shared /var/lib/nixos bind-mount).
        users.mutableUsers = false;

        services.userborn = {
          enable = true;
          # outside /etc to survive an etc.overlay; persisted on ephemeral hosts.
          passwordFilesLocation = "/var/lib/nixos";
        };
      }
      // lib.optionalAttrs (options ? clan) {
        # uids and gids are auto-allocated and recorded here. without this map a
        # restored host hands out different numbers than the ownership on disk.
        clan.core.state.userborn.folders = [ config.services.userborn.passwordFilesLocation ];
      };
    };
}

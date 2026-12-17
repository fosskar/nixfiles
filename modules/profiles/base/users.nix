{
  nixfiles.profiles.base.nixos =
    {
      config,
      lib,
      options,
      ...
    }:
    {
      config = {
        # preservation forces this true (userborn deadlocks on /var/lib/nixos bind-mount)
        users.mutableUsers = false;

        services.userborn = {
          enable = true;
          # outside /etc to survive an etc.overlay; persisted on ephemeral hosts.
          passwordFilesLocation = "/var/lib/nixos";
        };
      }
      // lib.optionalAttrs (options ? clan) {
        # preserve auto-allocated uid/gid map across restores
        clan.core.state.userborn.folders = [ config.services.userborn.passwordFilesLocation ];
      };
    };
}

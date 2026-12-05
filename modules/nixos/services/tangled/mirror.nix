{
  # mirrors public, non-fork github repositories into the tangled knot,
  # creating missing repos and publishing their atproto declarations.
  # adapted from pinpox/nixos clan-service-modules/tangled.
  flake.modules.nixos.tangledMirror =
    {
      flake-self,
      config,
      lib,
      pkgs,
      ...
    }:
    let
      githubUser = "fosskar";
      knotHost = config.services.tangled.knot-rs.settings.server.hostname;
      ownerDid = builtins.head config.services.tangled.knot-rs.settings.server.admins;
      interval = "15min";
      forks = [ ];
      exclude = [ ];
      mirror = pkgs.writers.writePython3Bin "tangled-mirror" {
        flakeIgnore = [
          "E501" # long lines
          "E126" # continuation indent
          "W503" # line break before binary operator
        ];
      } (builtins.readFile ./mirror.py);
    in
    {
      # atproto app password of the owner account. creates repos on the knot,
      # writes their declaration records and mints the push tokens.
      clan.core.vars.generators.tangled-mirror = {
        files.app-password = { };
        prompts.app-password = {
          type = "hidden";
          persist = true;
          description = "atproto app password for ${flake-self.domains.public} (Tangled GitHub mirror)";
        };
      };

      systemd.services.tangled-mirror = {
        description = "Mirror public GitHub repositories of ${githubUser} to ${knotHost}";
        after = [
          "network-online.target"
          "knot-rs.service"
        ];
        wants = [ "network-online.target" ];
        path = [ pkgs.git ];
        environment = {
          GITHUB_USER = githubUser;
          OWNER_DID = ownerDid;
          KNOT_HOST = knotHost;
          FORKS = builtins.toJSON forks;
          EXCLUDE = builtins.toJSON exclude;
          GIT_TERMINAL_PROMPT = "0";
        };
        serviceConfig = {
          Type = "oneshot";
          ExecStart = lib.getExe mirror;
          DynamicUser = true;
          StateDirectory = "tangled-mirror";
          LoadCredential = [
            "app-password:${config.clan.core.vars.generators.tangled-mirror.files.app-password.path}"
          ];
          # the first run clones every repository; later runs are mostly a
          # single 304 from GitHub.
          TimeoutStartSec = "6h";
          Nice = 10;
          IOSchedulingClass = "idle";
        };
      };

      # a oneshot's timer never starts a run while the previous one is active.
      systemd.timers.tangled-mirror = {
        wantedBy = [ "timers.target" ];
        timerConfig = {
          OnBootSec = "2min";
          OnUnitInactiveSec = interval;
        };
      };
    };
}

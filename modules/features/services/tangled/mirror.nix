{
  nixfiles.features.tangledMirror.nixos =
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
          # first run clones all repos; later runs are mostly a single 304
          TimeoutStartSec = "6h";
          Nice = 10;
          IOSchedulingClass = "idle";
        };
      };

      systemd.timers.tangled-mirror = {
        wantedBy = [ "timers.target" ];
        timerConfig = {
          OnBootSec = "2min";
          OnUnitInactiveSec = interval;
        };
      };
    };
}

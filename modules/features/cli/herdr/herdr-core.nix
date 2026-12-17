{
  nixfiles.features.herdr-core.configure =
    {
      machines ? [ ],
    }:
    {
      homeManager.programs.herdr-core.machines = machines;
    };

  nixfiles.features.herdr-core.homeManager =
    {
      config,
      inputs,
      pkgs,
      lib,
      ...
    }:
    let
      herdr-core = inputs.llm-agents.packages.${pkgs.stdenv.hostPlatform.system}.herdr-core;
      hc = lib.getExe herdr-core;
      jq = lib.getExe pkgs.jq;
      machines = config.programs.herdr-core.machines;
    in
    {
      options.programs.herdr-core.machines = lib.mkOption {
        type = lib.types.listOf lib.types.str;
        default = [ ];
        example = [ "workspace" ];
        description = "ssh targets the local core adds as machines of the same name; removing one does not remove it from the core.";
      };

      config = {
        home.packages = [ herdr-core ];

        xdg.configFile = {
          "herdr-core/config.toml".text = ''
            restore_screen = true
          '';
          "herdr-core/templates".source = ./templates;
        };

        llm.externalSkills.herdr-core = "${herdr-core}/share/skills/herdr-core/herdr-core/SKILL.md";

        # Core stores remote IDs in machines.json, so register missing targets via retrying SSH unit.
        systemd.user.services.herdr-core-machines = lib.mkIf (machines != [ ]) {
          Unit.Description = "add herdr-core machines";
          Service = {
            Type = "oneshot";
            Restart = "on-failure";
            RestartSec = 60;
            ExecStart = toString (
              pkgs.writeShellScript "herdr-core-machines" ''
                set -eu
                have=$(${hc} machine ls --json | ${jq} -r '.machines[].name')
                for m in ${lib.escapeShellArgs machines}; do
                  printf '%s\n' "$have" | grep -qxF "$m" || ${hc} machine add "$m" --name "$m"
                done
              ''
            );
          };
          Install.WantedBy = [ "default.target" ];
        };
      };
    };
}

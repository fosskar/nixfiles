_: {
  # Binds IPv4 0.0.0.0 only; clients dial NetBird IPv4 (pairing URL in user journal).
  flake.modules.homeManager.orcaServer =
    {
      inputs,
      osConfig,
      pkgs,
      self,
      ...
    }:
    let
      llmPackages = inputs.llm-agents.packages.${pkgs.stdenv.hostPlatform.system};
      inherit (llmPackages) orca;
      pairingAddress = "${osConfig.networking.hostName}.nb.${self.domains.public}";
    in
    {
      home.packages = [
        orca
        llmPackages.agent-browser
      ];

      # Stubs from stablyai/orca v1.4.224; computer-use omitted on headless server.
      llm.externalSkills = {
        orchestration = ./skills/orchestration/SKILL.md;
        orca-cli = ./skills/orca-cli/SKILL.md;
      };

      # Unset leaked Xvfb :99 (breaks OSC 52 clipboard) and use shared fish history.
      programs.fish.interactiveShellInit = ''
        if test "$TERM_PROGRAM" = Orca; and test "$DISPLAY" = :99
          set -e DISPLAY
        end
        if string match -q 'orca_*' -- "$fish_history"
          set -gx fish_history fish
        end
      '';

      systemd.user.services.orca-server = {
        Unit.Description = "Orca headless runtime";
        Service = {
          ExecStart = "${orca}/bin/orca serve --port 6768 --pairing-address ${pairingAddress}";
          WorkingDirectory = "%h";
          # HM user units lack PATH; expose user and system profiles for agents.
          Environment = [
            "PATH=/run/wrappers/bin:/etc/profiles/per-user/%u/bin:/run/current-system/sw/bin"
            "ORCA_TELEMETRY_DISABLED=1"
            # Orca terminal ignores fish's DA1 query, causing a 10s startup stall.
            "fish_features=no-query-term"
          ];
          Restart = "on-failure";
          RestartSec = 5;
        };
        Install.WantedBy = [ "default.target" ];
      };
    };
}

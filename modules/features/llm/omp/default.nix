_: {
  nixfiles.features.llm.omp.homeManager =
    {
      inputs,
      pkgs,
      lib,
      ...
    }:
    let
      extensionRoot = inputs.pi-pack + "/extensions";
      extensionFiles = removeAttrs (builtins.readDir extensionRoot) [
        "pi-to-PI"
      ];
      extensionEntries = lib.mapAttrs' (
        name: _: lib.nameValuePair ".omp/agent/extensions/${name}" { source = extensionRoot + "/${name}"; }
      ) extensionFiles;

      ompSettings = {
        setupVersion = 1;
        statusLine = {
          transparent = true;
          compactThinkingLevel = true;
          # Named presets ignore leftSegments/rightSegments.
          preset = "custom";
          leftSegments = [
            "model"
            "mode"
            "path"
            "git"
            "pr"
            "usage"
          ];
          rightSegments = [ "session_name" ];
          segmentOptions = {
            model.showThinkingLevel = true;
            path = {
              abbreviate = true;
              maxLength = 40;
              stripWorkPrefix = true;
            };
            git = {
              # Colocated jj detaches git HEAD -> literal "detached" (oh-my-pi#3582).
              showBranch = false;
              showStaged = true;
              showUnstaged = true;
              showUntracked = true;
            };
          };
        };
        hideThinkingBlock = true;
        showTokenUsage = false;
        display.showTokenUsage = false;
        personality = "pragmatic";
        advisor.enabled = true;
        symbolPreset = "nerd";
        collapseChangelog = true;
        followUpMode = "all";
        web_search.enabled = false;
        defaultThinkingLevel = "auto";
        stt.enabled = false;
        startup = {
          quiet = true;
          setupWizard = false;
          checkUpdate = false;
        };
        autolearn.enabled = true;
        features.unexpectedStopDetection = true;
        compaction.handoffSaveToDisk = true;
        memory.backend = "mnemopi";
        mnemopi.scoping = "per-project-tagged";
        mnemopi.polyphonicRecall = true;
        lsp.formatOnWrite = true;
        github.enabled = true;
        secrets.enabled = true;
        vault.enabled = true;
      };
      ompSettingsFile = pkgs.writeText "omp-settings-overlay.json" (builtins.toJSON ompSettings);

      omp = inputs.llm-agents.packages.${pkgs.stdenv.hostPlatform.system}.omp;

      # Store path must end in .ts: omp picks its parser from the resolved symlink extension.
      rtkExtension =
        pkgs.runCommand "rtk-omp-extension.ts"
          {
            nativeBuildInputs = [ inputs.llm-agents.packages.${pkgs.stdenv.hostPlatform.system}.rtk ];
          }
          ''
            export HOME="$PWD"
            rtk init -g --agent pi
            cp "$HOME/.pi/agent/extensions/rtk.ts" "$out"
          '';

      # Buzz needs explicit `acp` arg and absolute path (desktop app lacks login PATH).
      buzzHarness = {
        id = "omp";
        label = "Oh My Pi";
        command = lib.getExe omp;
        args = [ "acp" ];
      };
    in
    {
      home.packages = [ omp ];

      programs.git.ignores = [ ".omp/" ];

      home.file = {
        ".omp/agent/AGENTS.md".source = ../AGENTS.md;
        ".omp/agent/extensions/rtk.ts".source = rtkExtension;
        ".local/share/xyz.block.buzz.app/custom_harnesses/omp.json".source =
          pkgs.writeText "buzz-harness-omp.json" (builtins.toJSON buzzHarness);
      }
      // extensionEntries;

      # Merge into writable config.yml because omp persists runtime settings there.
      home.activation.ompSettings = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
        config="$HOME/.omp/agent/config.yml"
        mkdir -p "$(dirname "$config")"
        if [ -f "$config" ]; then
          ${pkgs.yq-go}/bin/yq eval-all 'select(fileIndex == 0) * select(fileIndex == 1)' \
            "$config" "${ompSettingsFile}" > "$config.tmp"
          mv "$config.tmp" "$config"
        else
          ${pkgs.yq-go}/bin/yq -P '.' "${ompSettingsFile}" > "$config"
          chmod 644 "$config"
        fi
      '';
    };
}

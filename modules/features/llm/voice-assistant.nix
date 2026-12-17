{ nixfiles, ... }:
{
  nixfiles.features.voice-assistant.homeManager =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      systemPrompt = pkgs.writeText "voice-assistant-prompt.md" ''
        ${builtins.readFile nixfiles.features.llm.meta.souls.rocky}

        ## voice assistant

        You run on simon's desktop (NixOS, umbriel compositor, noctalia shell) and act on it with the run_shell tool.
        You hear him directly. Your reply is read aloud by a text-to-speech voice.

        - one to three short sentences; plain words only, no markdown, lists, code, paths, or urls
        - when a request needs a command, call run_shell at once and say nothing first; speak only after you have the result
        - start gui apps with `umbriel msg spawn <cmd>` or `focus-or-spawn <app-id> <cmd>`, never as a child of the shell
        - volume: `wpctl`; media: `playerctl`; shell panels: `noctalia msg`
        - before anything that deletes, overwrites, installs, sends, buys, or shuts down, say what you will run and wait for a yes in his next message
        - when you did not understand the audio, say so and ask again
      '';

      start = pkgs.writeShellApplication {
        name = "voice-assistant-start";
        runtimeInputs = [ config.programs.pi-coding-agent.package ];
        text = ''
          # Ignore SIGUSR1 until Python installs its handler (avoids early toggle crash).
          trap "" USR1
          OPENROUTER_API_KEY=$(pi auth print-bearer-token --provider openrouter)
          export OPENROUTER_API_KEY
          # Expose user and system tools to the shell tool.
          export PATH="$PATH:/etc/profiles/per-user/$USER/bin:/run/current-system/sw/bin"
          exec ${lib.getExe pkgs.local.voice-assistant}
        '';
      };
    in
    {
      systemd.user.services.voice-assistant = {
        Unit = {
          Description = "Voice assistant";
          PartOf = [ "graphical-session.target" ];
          After = [ "graphical-session.target" ];
        };
        Service = {
          ExecStart = lib.getExe start;
          Environment = [
            "VOICE_ASSISTANT_PROMPT=${systemPrompt}"
            # Native audio input (~1.2s latency vs ~1.9s with separate STT).
            "VOICE_ASSISTANT_MODEL=openai/gpt-audio-mini"
            # Fish Audio is non-ZDR; requires ZDR off for "all other models" on OpenRouter.
            "VOICE_ASSISTANT_TTS_MODEL=fish-audio/s2.1-pro"
            # the rocky voice from https://github.com/cgro00/desk-robot, a fan clone
            "VOICE_ASSISTANT_VOICE=6dd07916890445e59c5f019ad0fc7879"
          ];
          Restart = "on-failure";
          RestartSec = 5;
        };
        Install.WantedBy = [ "graphical-session.target" ];
      };

      # SIGUSR1 toggles listening.
      programs.umbriel.settings.keybinds."Alt+Shift+Space" = {
        action = "spawn systemctl --user kill --kill-whom=main --signal=SIGUSR1 voice-assistant.service";
        repeat = false;
      };
    };
}

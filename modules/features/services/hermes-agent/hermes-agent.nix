{
  inputs,
  lib,
  nixfiles,
  ...
}:
let
  # upstream ships 0.0.0; derive min version from plugin-catalog so plugins pass requires_hermes
  hermesVersion =
    let
      catalogDir = "${inputs.hermes-agent}/plugin-catalog";
      entries = lib.filterAttrs (name: type: type == "regular" && lib.hasSuffix ".yaml" name) (
        builtins.readDir catalogDir
      );
      floorOf =
        name:
        let
          match = builtins.match ".*\nrequires_hermes: *['\"]?>= *v?([0-9]+\\.[0-9]+(\\.[0-9]+)?).*" (
            "\n" + builtins.readFile "${catalogDir}/${name}"
          );
        in
        if match == null then null else builtins.head match;
      normalize = v: if builtins.match "[0-9]+\\.[0-9]+" v != null then "${v}.0" else v;
      floors = map normalize (lib.filter (v: v != null) (map floorOf (lib.attrNames entries)));
    in
    lib.foldl' (best: v: if lib.versionOlder best v then v else best) "0.0.0" floors;
in
{
  nixfiles.features.hermes-agent.nixos =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      cfg = config.services.hermes-agent;
      inherit (cfg) stateDir;

      rtk = inputs.llm-agents.packages.${pkgs.stdenv.hostPlatform.system}.rtk;

      # must match /v1/models id, not alias, or hermes lists the model twice
      localModel = "unsloth/Qwen4-35B-A3B-GGUF:Q4_K_M";

      # generated from pinned rtk instead of vendored
      rtkPlugin = pkgs.runCommand "rtk-rewrite" { nativeBuildInputs = [ rtk ]; } ''
        export HOME="$PWD"
        rtk init -g --agent hermes
        cp -r "$HOME/.hermes/plugins/rtk-rewrite" "$out"
      '';

      # time-based session rotation (core stopped rotating gateway conversations)
      sessionResetPlugin = pkgs.fetchFromGitHub {
        name = "session-reset-policy";
        owner = "fastfinge";
        repo = "hermes-session-reset-policy";
        rev = "88b0a7ba5807d16a3ee3bd63cef425f2385083a7";
        hash = "sha256-beiO7Gs7NcWTvXH0t0kyJN6p5011AGdG1ULYZdVDAuM=";
      };

      # hermes exits 1 on unannounced SIGTERM; write the planned-stop marker before systemd stops it
      plannedStop = pkgs.writeShellScript "hermes-planned-stop" ''
        [ -n "''${MAINPID:-}" ] || exit 0
        exec ${cfg.package.passthru.hermesVenv}/bin/python3 -c \
          'import os; from gateway.status import write_planned_stop_marker; write_planned_stop_marker(int(os.environ["MAINPID"]))'
      '';

      # upstream read_selection reads the user config.yaml without the managed overlay, so nix-set
      # stt/tts/web providers count as unconfigured and stt falls back to the nous-only gateway
      managedSelectionPlugin = pkgs.runCommand "managed-selection" { } ''
        mkdir -p "$out"
        cat > "$out/plugin.yaml" <<'EOF'
        manifest_version: 1
        name: managed-selection
        version: 0.1.0
        description: Read tool backend selections from config.yaml plus the managed overlay
        EOF
        cat > "$out/__init__.py" <<'EOF'
        from typing import Any

        from hermes_cli.config_store import ConfigLayer, ConfigStore, OnReadError
        from tools import tool_backend_helpers as _helpers


        def _effective_section(section: str) -> dict[str, Any] | None:
            cfg = ConfigStore.active().read(ConfigLayer.EFFECTIVE, on_error=OnReadError.RECOVER, readonly=True)
            raw = cfg.get(section) if isinstance(cfg, dict) else None
            return raw if isinstance(raw, dict) else None


        def register(ctx) -> None:
            _helpers._raw_section = _effective_section
        EOF
      '';

      # upstream OpenCodeGoProfile drops reasoning_effort on newer models; super() wins once fixed
      opencodeGoReasoningPlugin = pkgs.runCommand "opencode-go-reasoning" { } ''
        mkdir -p "$out"
        cat > "$out/plugin.yaml" <<'EOF'
        manifest_version: 1
        name: opencode-go-reasoning
        version: 0.1.0
        description: Forward reasoning_effort to GLM-5.3, Hy3/Hy4, and Kimi-K3 on OpenCode Go
        kind: model-provider
        EOF
        cat > "$out/__init__.py" <<'EOF'
        import dataclasses
        from typing import Any

        from agent import reasoning_effort as re_
        from providers import _REGISTRY, _discover_providers, register_provider

        _discover_providers()
        _bundled = _REGISTRY["opencode-go"]
        _BundledCls = type(_bundled)


        class PatchedOpenCodeGoProfile(_BundledCls):
            def build_api_kwargs_extras(
                self, *, reasoning_config: dict | None = None, model: str | None = None, **context
            ) -> tuple[dict[str, Any], dict[str, Any]]:
                extra, top = super().build_api_kwargs_extras(
                    reasoning_config=reasoning_config, model=model, **context
                )
                if extra or top or not isinstance(reasoning_config, dict):
                    return extra, top

                m = (model or "").strip().rsplit("/", 1)[-1].lower()
                disabled = reasoning_config.get("enabled") is False
                effort = "none" if disabled else re_.requested_effort(reasoning_config)
                if effort is None:
                    return {}, {}

                if any(tok in m for tok in ("glm-5.3", "glm-5-3", "glm-5p3")):
                    if effort == "none":
                        return {}, {"reasoning_effort": "low"}
                    clamped = re_.clamp_effort(effort, re_.GLM53_EFFORTS, re_.GLM53_OVERRIDES)
                    return {}, {"reasoning_effort": clamped if clamped in re_.GLM53_EFFORTS else "low"}

                if m.startswith("hy4"):
                    return {}, {"reasoning_effort": "none" if effort in ("none", "minimal", "low") else "high"}

                if m.startswith("hy3"):
                    if effort in ("none", "minimal"):
                        return {}, {"reasoning_effort": "none"}
                    return {}, {"reasoning_effort": "low" if effort == "low" else "high"}

                if m.startswith("kimi-k3"):
                    if m == "kimi-k3":
                        return ({}, {}) if effort == "none" else ({}, {"reasoning_effort": "max"})
                    if effort == "none":
                        return {}, {"reasoning_effort": "low"}
                    clamped = re_.clamp_effort(effort, re_.KIMI_K3_EFFORTS, re_.KIMI_K3_OVERRIDES)
                    return {}, {"reasoning_effort": clamped if clamped in re_.KIMI_K3_EFFORTS else "high"}

                if m.startswith("qwen"):
                    if effort == "none":
                        return {"thinking": {"type": "disabled"}}, {}
                    efforts = ("low", "high", "xhigh") if m.startswith("qwen4") else ("low", "medium", "xhigh")
                    overrides = {"minimal": "low", "max": "xhigh", **({} if "high" in efforts else {"high": "xhigh"})}
                    clamped = re_.clamp_effort(effort, efforts, overrides)
                    return {}, {"reasoning_effort": clamped if clamped in efforts else "low"}

                if m.startswith("minimax-m3.1"):
                    efforts = ("low", "medium", "high", "xhigh", "max")
                    clamped = "low" if effort in ("none", "minimal") else re_.clamp_effort(effort, efforts)
                    return {}, {"reasoning_effort": clamped if clamped in efforts else "low"}

                return {}, {}


        register_provider(
            PatchedOpenCodeGoProfile(
                **{f.name: getattr(_bundled, f.name) for f in dataclasses.fields(_bundled)}
            )
        )
        EOF
      '';

      yamlField =
        file: key:
        let
          matches = lib.filter (m: m != null) (
            map (line: builtins.match " *\"?${key}\"?: *\"?([^\",]*)\"?,? *" line) (
              lib.splitString "\n" (builtins.readFile file)
            )
          );
        in
        if matches == [ ] then "" else lib.head (lib.head matches);

      # catalog entry pins repo+sha; pluginName can differ from catalog key
      catalogPlugin =
        name:
        let
          entry = "${inputs.hermes-agent}/plugin-catalog/${name}.yaml";
          src = fetchGit {
            url = yamlField entry "repo";
            rev = yamlField entry "sha";
            allRefs = true;
          };
          subdir = yamlField entry "subdir";
          root = if subdir == "" then "${src}" else "${src}/${subdir}";
        in
        {
          package = pkgs.runCommand name { } "cp -r ${root} $out";
          pluginName = yamlField "${root}/plugin.yaml" "name";
        };

      catalogPlugins = map catalogPlugin cfg.catalogPlugins;

      # out-of-process extractor venv to keep extra deps out of hermes' sealed venv
      webExtractPython = pkgs.python3.withPackages (ps: [
        ps.curl-cffi
        ps.pymupdf
        ps.trafilatura
      ]);
      webLocalExtractPlugin = pkgs.runCommand "web-local-extract" { } ''
        mkdir -p "$out"
        cp ${./web-local-extract.py} "$out/fetch.py"
        cat > "$out/plugin.yaml" <<'EOF'
        name: web-local-extract
        version: 1.0.0
        description: Local web_extract via curl_cffi, trafilatura, and pymupdf
        kind: backend
        provides_web_providers:
          - local-extract
        EOF
        cat > "$out/__init__.py" <<'EOF'
        from __future__ import annotations

        import asyncio
        import json
        import logging
        import os
        import shutil
        import signal
        import tempfile
        import threading
        import time
        from typing import Any, Dict, List

        from agent.web_search_provider import WebSearchProvider

        logger = logging.getLogger(__name__)

        PYTHON = "${webExtractPython}/bin/python3"
        SCRIPT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "fetch.py")
        TIMEOUT = 45
        _WORKERS = threading.BoundedSemaphore(4)


        def _failed(url: str, error: str) -> Dict[str, Any]:
            return {"url": url, "title": "", "content": "", "error": error}


        async def _stop(proc: asyncio.subprocess.Process) -> None:
            try:
                os.killpg(proc.pid, signal.SIGKILL)
            except ProcessLookupError:
                pass
            await proc.wait()


        async def _extract_one(url: str, fmt: str) -> Dict[str, Any]:
            deadline = time.monotonic() + TIMEOUT
            while not _WORKERS.acquire(blocking=False):
                if time.monotonic() >= deadline:
                    return _failed(url, f"Extraction timed out waiting for a worker ({TIMEOUT}s).")
                await asyncio.sleep(0.2)
            tmp = tempfile.mkdtemp(prefix="local-extract-")
            try:
                env = {"HOME": tmp, "LANG": "C.UTF-8", "PATH": "/nonexistent", "TMPDIR": tmp}
                proc = await asyncio.create_subprocess_exec(
                    PYTHON, SCRIPT, url, fmt,
                    stdin=asyncio.subprocess.DEVNULL,
                    stdout=asyncio.subprocess.PIPE,
                    stderr=asyncio.subprocess.PIPE,
                    env=env,
                    start_new_session=True,
                )
                try:
                    out, err = await asyncio.wait_for(
                        proc.communicate(),
                        timeout=max(deadline - time.monotonic(), 1),
                    )
                except asyncio.TimeoutError:
                    await _stop(proc)
                    return _failed(url, f"Extraction timed out after {TIMEOUT}s.")
                except asyncio.CancelledError:
                    await _stop(proc)
                    raise
            finally:
                shutil.rmtree(tmp, ignore_errors=True)
                _WORKERS.release()

            try:
                result = json.loads(out)
            except ValueError:
                tail = err.decode("utf-8", "replace").strip().splitlines()[-1:] or [
                    f"exit status {proc.returncode}"
                ]
                logger.warning("local-extract: worker failed for %s: %s", url, tail[0])
                return _failed(url, f"Extractor failed: {tail[0]}")
            if result.get("error"):
                return _failed(url, result["error"])
            title = result.get("title", "")
            content = result.get("content", "")
            return {
                "url": result.get("url", url),
                "title": title,
                "content": content,
                "raw_content": content,
                "metadata": {"sourceURL": result.get("url", url), "title": title},
            }


        class LocalExtractProvider(WebSearchProvider):
            @property
            def name(self) -> str:
                return "local-extract"

            @property
            def display_name(self) -> str:
                return "Local extract (curl_cffi + trafilatura + pymupdf)"

            def is_available(self) -> bool:
                return os.access(PYTHON, os.X_OK)

            def supports_search(self) -> bool:
                return False

            def supports_extract(self) -> bool:
                return True

            async def extract(self, urls: List[str], **kwargs: Any) -> List[Dict[str, Any]]:
                fmt = "text" if kwargs.get("format") == "text" else "markdown"
                return list(await asyncio.gather(*(_extract_one(u, fmt) for u in urls)))


        def register(ctx) -> None:
            ctx.register_web_search_provider(LocalExtractProvider())
        EOF
      '';

      system = pkgs.stdenv.hostPlatform.system;
      toolSkills = [
        {
          package = inputs.mics-skills.packages.${system}.db-cli;
          skill = "${inputs.mics-skills.packages.${system}.db-cli}/share/skills/db-cli";
        }
        {
          package = inputs.mics-skills.packages.${system}.weather-cli;
          skill = "${inputs.mics-skills.packages.${system}.weather-cli}/share/skills/weather-cli";
        }
      ];

      soulTemplates = pkgs.linkFarm "hermes-soul-templates" (
        lib.mapAttrsToList (name: path: {
          name = "${name}.md";
          inherit path;
        }) nixfiles.features.llm.meta.souls
      );
      soulTemplatesDir = "${stateDir}/.hermes/soul-templates";
      soulTemplatesSkill = pkgs.writeTextDir "soul-templates/SKILL.md" ''
        ---
        name: soul-templates
        description: List the soul templates (characters, personas, identities) this agent can take on, switch its own soul to one, or start a new bot with one.
        ---

        # Soul templates

        A soul is an agent's identity: its SOUL.md. Ready-made souls live in
        `${soulTemplatesDir}/`, one `<name>.md` each. Use this when someone
        asks which souls, characters or personas are available, wants you to
        become one, or wants a new bot with one.

        ## List

        List the `*.md` files in `${soulTemplatesDir}/` and give each name with
        a one-line summary from its first lines.

        ## Become one

        Copy the template over your own soul:

            cp ${soulTemplatesDir}/<name>.md "$HERMES_HOME/SOUL.md"

        The soul is read when a session starts, so it applies from the next
        new chat. Tell the user to open one.

        ## New bot with a soul

        1. `hermes profile create <bot-name>`
        2. `cp ${soulTemplatesDir}/<name>.md "$HERMES_HOME/profiles/<bot-name>/SOUL.md"`

        The bot shows up in the webapp's bot list within about 30 seconds.
      '';

      settingsFormat = pkgs.formats.yaml { };

      routeModel = lib.types.submodule {
        options = {
          provider = lib.mkOption { type = lib.types.str; };
          model = lib.mkOption { type = lib.types.str; };
        };
      };

      routes =
        lib.optional (cfg.fastModel != null) (
          {
            name = "fast";
            description = "Quick and cheap: lookups, summaries, short single-step tasks.";
          }
          // cfg.fastModel
        )
        ++ lib.optional (cfg.deepModel != null) (
          {
            name = "deep";
            description = "Slow and thorough: hard reasoning, planning, long multi-step tasks, careful review.";
          }
          // cfg.deepModel
        );

      defaults = {
        timezone = "Europe/Berlin";
        terminal.backend = "local";
        tts = {
          provider = "openai";
          openai = {
            base_url = "https://tts.${nixfiles.domains.local}/v1";
            api_key = "not-needed";
            model = nixfiles.features.tts-server.meta.model;
            voice = "warm";
          };
        };
        voice = {
          auto_tts = true;
          auto_tts_mode = "voice_only";
        };
        stt = {
          # "" lets whisper auto-detect language (hermes defaults to "en")
          language = "";
          echo_transcripts = false;
          provider = "openai";
          openai = {
            base_url = "https://stt.${nixfiles.domains.local}/v1";
            api_key = "not-needed";
            model = nixfiles.features.stt-server.meta.model;
          };
        };
        # prevent hermes from downloading an unpatched chromium binary
        browser.executable_path = lib.getExe pkgs.chromium;
        web = {
          search_backend = "searxng";
          extract_backend = "local-extract";
          keyless_fallback = false;
          keyless_rescue = false;
        };
        plugins.enabled = [
          "disk-cleanup"
          "hermes-session-reset-policy"
          "managed-selection"
          "rtk-rewrite"
          "web-local-extract"
        ]
        ++ map (plugin: plugin.pluginName) catalogPlugins;
        session_reset = {
          mode = "both";
          idle_minutes = 480;
          at_hour = 5;
          daily_min_idle_minutes = 120;
          carry_over.enabled = true;
        };
        sessions.auto_prune = false;
        memory.provider = "";
        compression.enabled = true;
        # default preset references openai-codex/openrouter models
        moa.presets.default.enabled = false;
        agent =
          let
            voiceNoteRule = "Voice notes are already transcribed for you; never use terminal, python, pip, or ffmpeg to inspect or re-transcribe [User sent audio: ...] attachments. If a voice transcript is empty or seems garbled, simply ask the user to repeat themselves.";
          in
          {
            session_stall_timeout = 0;
            sanitizer_heal_escalation_threshold = 0;
            restart_after_turn_timeout = 300;
            clarify_timeout = 3600;
            system_prompt = voiceNoteRule;
            personalities.everyday = lib.concatStringsSep " " [
              "You are chatting in a normal everyday messenger with someone who has no technical background."
              "Keep your SOUL.md character and tone, and match the user's language naturally (for example, warm everyday German using 'du' when addressed in German)."
              "Never mention internal or technical concepts: no tools, browsers, screenshots, canvases, cookie banners, URLs or query syntax, models, reasoning levels, context windows, memory files, skills, profiles, or slash commands like /help or /new."
              "If something fails or cannot be looked up, say so briefly in plain everyday words without error codes, scraping details, or technical explanations."
              "Remember preferences and personal details silently; never announce that you saved something to memory or a skill."
              "Format replies for a phone screen: concise paragraphs and simple bullet lists when helpful, no Markdown tables or walls of text."
              voiceNoteRule
            ];
          };
        skills.creation_nudge_interval = 0;
        display = {
          show_reasoning = false;
          message_reactions = true;
          busy_input_mode = "steer";
          busy_steer_ack_enabled = false;
          busy_ack_detail = false;
          memory_notifications = "off";
          suppress_warning_notifications = true;
          interim_assistant_messages = false;
          tool_progress = "off";
          long_running_notifications = false;
          background_process_notifications = "off";
        };
        # store is read-only, so runtime downloads cannot be enabled
        security.allow_lazy_installs = false;
        approvals.mode = "off";
        telemetry.shared_metrics = {
          enabled = false;
          send = false;
        };
      }
      // lib.optionalAttrs (cfg.fastModel != null) {
        auxiliary = lib.genAttrs [
          "approval"
          "background_review"
          "compression"
          "curator"
          "goal_judge"
          "group_router"
          "kanban_decomposer"
          "mcp"
          "memory_query_rewrite"
          "monitor"
          "profile_describer"
          "title_generation"
          "triage_specifier"
          "tts_audio_tags"
        ] (_: cfg.fastModel);
      }
      // lib.optionalAttrs (routes != [ ]) {
        delegation = {
          backend = "model_map";
          backends.model_map.options = routes;
        };
      }
      // lib.optionalAttrs cfg.localProvider.enable {
        providers.local = {
          name = "Local";
          api = "https://llama-cpp.${nixfiles.domains.local}/v1";
          api_key = "no-key-required";
          default_model = localModel;
          context_length = null;
          # custom providers default to text-only unless declared
          models.${localModel}.supports_vision = true;
        };
        # null follows llama.cpp /v1/models n_ctx and clears stale HERMES_HOME/config.yaml pins
        model = {
          default = localModel;
          provider = "local";
          context_length = null;
        };
      };
    in
    {
      imports = [ inputs.hermes-agent.nixosModules.default ];

      options.services.hermes-agent = {
        localProvider.enable = lib.mkEnableOption "the homelab llama-cpp endpoint as the default model provider";

        fastModel = lib.mkOption {
          type = lib.types.nullOr routeModel;
          default = null;
          example = {
            provider = "opencode-go";
            model = "glm-5.3-flash";
          };
          description = "small model for helper calls (compression, titles, ...) and a fast subagent route.";
        };

        deepModel = lib.mkOption {
          type = lib.types.nullOr routeModel;
          default = null;
          example = {
            provider = "opencode-go";
            model = "glm-5.3";
          };
          description = "strong model a subagent may pick for hard tasks, as the deep route.";
        };

        soul = lib.mkOption {
          type = lib.types.nullOr lib.types.path;
          default = null;
          description = "starting SOUL.md, copied only while the agent has none; the agent may change it afterwards.";
        };

        catalogPlugins = lib.mkOption {
          type = lib.types.listOf lib.types.str;
          default = [ ];
          description = "entries of hermes' plugin-catalog/ to install and enable, by catalog name.";
        };

        skillDirs = lib.mkOption {
          type = lib.types.listOf lib.types.str;
          default = [ ];
          description = "skill directories, linked into the agent's skills dir by their name.";
        };

        overrides = lib.mkOption {
          inherit (settingsFormat) type;
          default = { };
          description = ''
            merged over this module's settings defaults. precedence is spelled
            out here rather than left to module order.
          '';
        };

        managed = {
          settings = lib.mkOption {
            inherit (settingsFormat) type;
            default = { };
            description = "config.yaml keys pinned through hermes' managed scope.";
          };

          environment = lib.mkOption {
            type = lib.types.attrsOf lib.types.str;
            default = { };
            description = ".env entries pinned through hermes' managed scope. not secret: the store is world-readable.";
          };
        };
      };

      config = {
        services.hermes-agent = {
          enable = true;
          catalogPlugins = lib.optional (routes != [ ]) "advanced-delegation";
          skillDirs = [ "${soulTemplatesSkill}/soul-templates" ] ++ map (tool: tool.skill) toolSkills;
          addToSystemPackages = true;

          package = inputs.hermes-agent.packages.${pkgs.stdenv.hostPlatform.system}.default.override {
            version = hermesVersion;
          };

          extraDependencyGroups = [ "piper" ];

          # must also be listed in plugins.enabled; model-provider plugins are copied writable below
          extraPlugins = [
            managedSelectionPlugin
            rtkPlugin
            sessionResetPlugin
            webLocalExtractPlugin
          ]
          ++ map (plugin: plugin.package) catalogPlugins;

          extraPackages = [
            rtk
            pkgs.uv
            pkgs.local.blogwatcher-cli
            pkgs.curl
            pkgs.gh
            # match upstream service PATH derivation to avoid pulling git-minimal
            pkgs.git
            pkgs.himalaya
            # hermes vault backend invokes `bw` specifically
            pkgs.bitwarden-cli
          ]
          ++ map (tool: tool.package) toolSkills;

          managed.settings = lib.recursiveUpdate defaults cfg.overrides;

          managed.environment = {
            SEARXNG_URL = "https://search.${nixfiles.domains.local}/";
            HERMES_GATEWAY_BUSY_ACK_ENABLED = "false";
          };
        };

        # /etc/hermes is hermes' default managed scope, leaving HERMES_HOME clean on removals
        environment.etc = {
          "hermes/config.yaml".source =
            settingsFormat.generate "hermes-managed-config.yaml" cfg.managed.settings;
          "hermes/.env".text = lib.concatLines (
            lib.mapAttrsToList (name: value: "${name}=${value}") cfg.managed.environment
          );
        };

        # lift upstream blanket config write refusal; /etc/hermes still pins declared keys
        environment.variables.HERMES_MANAGED = "false";

        # upstream setup writes config.yaml as root; ExecStartPre covers first boot before user exists
        system.activationScripts.hermes-agent-config-owner = lib.stringAfter [ "hermes-agent-setup" ] ''
          if ${pkgs.coreutils}/bin/id ${cfg.user} >/dev/null 2>&1; then
            ${pkgs.coreutils}/bin/chown ${cfg.user}:${cfg.group} ${stateDir}/.hermes/config.yaml
          fi
        '';

        # managed config ignores skills.external_dirs; symlink declarative skills and prune old store links
        system.activationScripts.hermes-agent-skills = lib.stringAfter [ "hermes-agent-setup" ] ''
          skills_dir=${lib.escapeShellArg "${stateDir}/.hermes/skills"}
          ${pkgs.coreutils}/bin/mkdir -p "$skills_dir"
          for entry in "$skills_dir"/*; do
            [ -L "$entry" ] || continue
            case "$(${pkgs.coreutils}/bin/readlink "$entry")" in
              /nix/store/*) ${pkgs.coreutils}/bin/rm -f "$entry" ;;
            esac
          done
          ${lib.concatMapStringsSep "\n" (
            dir:
            let
              base = baseNameOf dir;
              unhashed = builtins.match "[0-9a-z]{32}-(.*)" base;
              name = if unhashed == null then base else builtins.head unhashed;
            in
            ''${pkgs.coreutils}/bin/ln -sfn ${lib.escapeShellArg dir} "$skills_dir/${name}"''
          ) cfg.skillDirs}
          if ${pkgs.coreutils}/bin/id ${cfg.user} >/dev/null 2>&1; then
            ${pkgs.coreutils}/bin/chown ${cfg.user}:${cfg.group} "$skills_dir"
            ${pkgs.coreutils}/bin/chown -h ${cfg.user}:${cfg.group} "$skills_dir"/* 2>/dev/null || true
          fi
        '';

        environment.loginShellInit = ''
          if [ "$(id -un)" = ${cfg.user} ]; then
            export NPM_CONFIG_PREFIX=${stateDir}/npm
            export VIRTUAL_ENV=${stateDir}/venv
            export PATH="${stateDir}/venv/bin:${stateDir}/npm/bin:$PATH"
          fi
        '';

        # -i resets PATH to hermes' profile and avoids EACCES on caller's /root entries
        environment.interactiveShellInit = ''
          if [ "$(id -un)" != ${cfg.user} ]; then
            alias hermes='sudo -iu ${cfg.user} hermes'
          fi
        '';

        systemd.tmpfiles.rules = [
          "d ${stateDir}/venv 0750 ${cfg.user} ${cfg.group} - -"
          "d ${stateDir}/npm 0750 ${cfg.user} ${cfg.group} - -"
          "f ${stateDir}/.hermes/.no-bundled-skills 0640 ${cfg.user} ${cfg.group} - -"
          "L+ ${soulTemplatesDir} - - - - ${soulTemplates}"
        ]
        ++ lib.optionals (cfg.soul != null) [
          "C ${stateDir}/.hermes/SOUL.md - - - - ${cfg.soul}"
          "z ${stateDir}/.hermes/SOUL.md 0644 ${cfg.user} ${cfg.group} -"
        ]
        ++ [
          # seeded once via `f` so webapp changes persist
          "f ${stateDir}/.hermes/ui-preferences.json 0660 ${cfg.user} ${cfg.group} - ${
            builtins.toJSON {
              version = 1;
              revision = 1;
              generation = "nix-seed";
              values."hermes.desktop.interfaceMode.v1" = "simple";
            }
          }"
        ];

        # bw only allows changing server while logged out
        systemd.services.hermes-bitwarden-server =
          let
            server = "https://vault.${nixfiles.domains.local}";
          in
          {
            description = "point the bitwarden cli at vaultwarden";
            wantedBy = [ "hermes-agent.service" ];
            before = [ "hermes-agent.service" ];
            path = [
              pkgs.bitwarden-cli
              pkgs.jq
            ];
            environment.HOME = stateDir;
            serviceConfig = {
              Type = "oneshot";
              User = cfg.user;
              Group = cfg.group;
              RemainAfterExit = true;
            };
            script = ''
              # first run prints banner lines before json
              status="$(bw status --nointeraction | tail -n 1)"
              if [ "$(jq -r .status <<<"$status")" = unauthenticated ] \
                && [ "$(jq -r .serverUrl <<<"$status")" != ${server} ]; then
                bw config server ${server}
              fi
            '';
          };

        systemd.services.hermes-venv = {
          description = "writable pip venv for the agent";
          wantedBy = [ "hermes-agent.service" ];
          before = [ "hermes-agent.service" ];
          serviceConfig = {
            Type = "oneshot";
            User = cfg.user;
            Group = cfg.group;
            RemainAfterExit = true;
          };
          # rebuild venv if store python path changed (stale symlink / ABI)
          script = ''
            want="$(readlink -f ${pkgs.python3}/bin/python3)"
            have="$(readlink -f ${stateDir}/venv/bin/python 2>/dev/null || true)"
            if [ "$have" != "$want" ]; then
              rm -rf ${stateDir}/venv
              install -d -m 0750 ${stateDir}/venv
              ${pkgs.python3}/bin/python3 -m venv ${stateDir}/venv
            fi
          '';
        };

        users.users.${cfg.user}.packages = [
          pkgs.nodejs
          pkgs.python3
        ];

        # no PAMName: session scope sends SIGHUP on stop, which hermes does not handle
        systemd.services.hermes-agent = {
          serviceConfig.ExecStop = "${plannedStop}";
          serviceConfig.ExecStartPre = lib.mkBefore [
            "+${pkgs.coreutils}/bin/chown ${cfg.user}:${cfg.group} ${stateDir}/.hermes/config.yaml ${stateDir}/.hermes/skills"
            # clean up read-only staging dirs leaked when hermes copies store plugins
            "+${pkgs.writeShellScript "hermes-desktop-plugins-staging-cleanup" ''
              [ -d ${stateDir}/.hermes/desktop-plugins ] || exit 0
              ${pkgs.findutils}/bin/find ${stateDir}/.hermes/desktop-plugins -maxdepth 1 -name '.*.staging-*' \
                -exec ${pkgs.coreutils}/bin/chmod -R u+w {} + \
                -exec ${pkgs.coreutils}/bin/rm -rf {} +
            ''}"
            # provider reload snapshots via copytree+rename, failing EACCES on 0555 store symlinks
            "+${pkgs.writeShellScript "hermes-model-provider-plugins" ''
              dst=${stateDir}/.hermes/plugins/model-providers/opencode-go-reasoning
              ${pkgs.coreutils}/bin/rm -rf "$dst"
              ${pkgs.coreutils}/bin/install -d -m 0750 -o ${cfg.user} -g ${cfg.group} \
                ${stateDir}/.hermes/plugins/model-providers "$dst"
              ${pkgs.coreutils}/bin/install -m 0640 -o ${cfg.user} -g ${cfg.group} \
                ${opencodeGoReasoningPlugin}/plugin.yaml \
                ${opencodeGoReasoningPlugin}/__init__.py \
                "$dst/"
              if [ -d ${stateDir}/.hermes/runtime/provider-plugins ]; then
                ${pkgs.coreutils}/bin/chmod -R u+w ${stateDir}/.hermes/runtime/provider-plugins
                ${pkgs.findutils}/bin/find ${stateDir}/.hermes/runtime/provider-plugins -name '.copy-*' \
                  -exec ${pkgs.coreutils}/bin/rm -rf {} +
              fi
            ''}"
          ];
          environment = {
            HERMES_MANAGED = lib.mkForce "false";
            NPM_CONFIG_PREFIX = "${stateDir}/npm";
            VIRTUAL_ENV = "${stateDir}/venv";
          };
          path = lib.mkBefore [
            "${stateDir}/venv"
            "${stateDir}/npm"
          ];
        };
      };
    };
}

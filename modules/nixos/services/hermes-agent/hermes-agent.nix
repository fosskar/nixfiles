{ inputs, lib, ... }:
let
  # upstream commits version 0.0.0 and only release jobs stamp the real one;
  # the flake package keeps 0.0.0, which fails every catalog plugin's
  # requires_hermes. derive the highest lower bound declared across the pinned
  # input's plugin catalog once so it tracks flake updates automatically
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
  # the engine plus this homelab's agent policy: model, voice, search backend,
  # plugins. identity, channels and skill selection come from the clan service
  # composing this with its channel features
  flake.modules.nixos.hermesAgent =
    {
      config,
      flake-self,
      lib,
      pkgs,
      ...
    }:
    let
      cfg = config.services.hermes-agent;
      inherit (cfg) stateDir;

      rtk = inputs.llm-agents.packages.${pkgs.stdenv.hostPlatform.system}.rtk;

      # the preset id /v1/models reports, not its alias: hermes lists the
      # configured name next to the discovered id, so an alias shows the one
      # model twice in the picker
      localModel = "unsloth/Qwen4-35B-A3B-GGUF:Q4_K_M";

      # generated, not vendored, so the plugin tracks the pinned rtk. `rtk
      # rewrite` is the single source of truth; the plugin only bridges
      # hermes' pre_tool_call payload to it
      rtkPlugin = pkgs.runCommand "rtk-rewrite" { nativeBuildInputs = [ rtk ]; } ''
        export HOME="$PWD"
        rtk init -g --agent hermes
        cp -r "$HOME/.hermes/plugins/rtk-rewrite" "$out"
      '';

      # upstream's OpenCodeGoProfile only maps reasoning_effort for glm-5.2,
      # kimi-k2 and deepseek-v4, dropping it on glm-5.3*, hy3/hy4* and kimi-k3*.
      # a user model-provider plugin shadows opencode-go in place; delegating to
      # super() first lets upstream's own mapping win once added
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

      # top-level scalar of a flat yaml file; enough for catalog entries and
      # plugin manifests, including the json-styled ones (hermes-terminal)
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

      # the catalog entry is the pin: repo + 40-hex sha, reviewed upstream and
      # bumped with the hermes-agent input. a full rev keeps fetchGit pure.
      # plugins.enabled matches the manifest name, which need not equal the
      # catalog key (hermes-memory-wiki ships as memory-wiki)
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

      # local web_extract worker in its own nix python env (curl_cffi + trafilatura + pymupdf)
      # so extraction runs out-of-process with coherent browser TLS and PDF support,
      # without injecting extra packages into hermes' sealed venv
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

      # cli tools that ship their own skill: the binary for the agent's PATH,
      # the skill dir for its skills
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

      # every soul in modules/llm/souls, for the agent to list and apply
      soulTemplates = pkgs.linkFarm "hermes-soul-templates" (
        lib.mapAttrsToList (name: path: {
          name = "${name}.md";
          inherit path;
        }) flake-self.llm.souls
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

      # models a subagent may pick instead of the main one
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
        # local gpu omnivoice server on nixbox through caddy; multilingual en/de
        # in one voice. piper stays installed in the venv as a fallback
        tts = {
          provider = "openai";
          openai = {
            base_url = "https://tts.${flake-self.domains.local}/v1";
            api_key = "not-needed";
            model = flake-self.ttsServer.model;
            voice = "warm";
          };
        };
        voice = {
          auto_tts = true;
          auto_tts_mode = "voice_only";
        };
        # the gpu stt server on nixbox, through its caddy route on :443;
        # it needs no key, but a hostname base_url is not treated as local
        stt = {
          # hermes defaults to "en"; "" lets whisper detect the language
          language = "";
          echo_transcripts = false;
          provider = "openai";
          openai = {
            base_url = "https://stt.${flake-self.domains.local}/v1";
            api_key = "not-needed";
            model = flake-self.sttServer.model;
          };
        };
        # hermes only runs a chromium from PATH on termux; elsewhere it would
        # download its own build, which does not run on nixos
        browser.executable_path = lib.getExe pkgs.chromium;
        # own searxng + local curl_cffi/trafilatura/pymupdf extractor instead of
        # paid cloud web apis; disabling keyless fallback/rescue keeps URLs on-host
        web = {
          search_backend = "searxng";
          extract_backend = "local-extract";
          keyless_fallback = false;
          keyless_rescue = false;
        };
        # standalone plugins are opt-in; bundled platform/backend ones
        # (matrix, searxng) auto-load and are not affected by this list
        plugins.enabled = [
          "disk-cleanup"
          "rtk-rewrite"
          "web-local-extract"
        ]
        ++ map (plugin: plugin.pluginName) catalogPlugins;
        # keep full chat history instead of silently pruning sessions after 90 days
        sessions.auto_prune = false;
        # built-in MEMORY.md/USER.md only; an instance can add a provider plugin
        memory.provider = "";
        # summarise old turns instead of hitting the context wall
        compression.enabled = true;
        # its default preset names openai-codex and openrouter models
        moa.presets.default.enabled = false;
        agent =
          let
            voiceNoteRule = "Voice notes are already transcribed for you; never use terminal, python, pip, or ffmpeg to inspect or re-transcribe [User sent audio: ...] attachments. If a voice transcript is empty or seems garbled, simply ask the user to repeat themselves.";
          in
          {
            session_stall_timeout = 0;
            sanitizer_heal_escalation_threshold = 0;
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
        # nothing is fetched at runtime: the store is read-only, so hermes could
        # never enable what it downloads (default plugins, left-core plugins)
        security.allow_lazy_installs = false;
        # no metrics upload to nous, and the consent dialog cannot turn it on
        telemetry.shared_metrics = {
          enabled = false;
          send = false;
        };
      }
      // lib.optionalAttrs (cfg.fastModel != null) {
        # background helper calls on the small model instead of the main one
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
        # advanced-delegation: a subagent may pick a route; one that picks
        # none runs on the main model
        delegation = {
          backend = "model_map";
          backends.model_map.options = routes;
        };
      }
      // lib.optionalAttrs cfg.localProvider.enable {
        providers.local = {
          name = "Local";
          api = "https://llama-cpp.${flake-self.domains.local}/v1";
          api_key = "no-key-required";
          default_model = localModel;
          context_length = null;
          # custom providers are treated as text-only unless vision is declared;
          # llama-cpp ships mmproj-F16.gguf for this model
          models.${localModel}.supports_vision = true;
        };
        # null context_length: hermes reads llama.cpp's per-slot meta.n_ctx from
        # /v1/models, so the window follows the llamaCpp module. the explicit null
        # overrides stale pins left in the writable HERMES_HOME/config.yaml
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

          # piper-tts for tts.provider; it is an optional extra outside the default package
          extraDependencyGroups = [ "piper" ];

          # symlinked into HERMES_HOME/plugins and gated by plugins.enabled
          # above; both halves are required or the hook silently never registers.
          # model-provider plugins (opencodeGoReasoningPlugin) cannot be symlinked
          # from the read-only store because providers.plugin_reload snapshots
          # them with shutil.copytree + os.rename, which fails with EACCES on
          # mode-0555 directories; they are installed as writable copies below.
          extraPlugins = [
            rtkPlugin
            webLocalExtractPlugin
          ]
          ++ map (plugin: plugin.package) catalogPlugins;

          extraPackages = [
            rtk
            pkgs.uv
            pkgs.local.blogwatcher-cli
            pkgs.curl
            pkgs.gh
            # upstream puts pkgs.git on the service PATH only, not in the user
            # profile; listing the same derivation avoids pulling git-minimal too
            pkgs.git
            pkgs.himalaya
            # bitwarden logins for the agent's vault backend; hermes calls bw, rbw does not fit
            pkgs.bitwarden-cli
          ]
          ++ map (tool: tool.package) toolSkills;

          managed.settings = lib.recursiveUpdate defaults cfg.overrides;

          managed.environment = {
            SEARXNG_URL = "https://search.${flake-self.domains.local}/";
            HERMES_GATEWAY_BUSY_ACK_ENABLED = "false";
          };
        };

        # hermes' managed scope (hermes_cli/managed_scope.py) reads /etc/hermes
        # by default when HERMES_MANAGED_DIR is unset, so the gateway, interactive
        # shells and cron workers all see the same pinned keys and env. upstream's
        # settings and environment stay empty, so activation copies no nix value
        # into HERMES_HOME and a key removed here leaves nothing behind
        environment.etc = {
          "hermes/config.yaml".source =
            settingsFormat.generate "hermes-managed-config.yaml" cfg.managed.settings;
          "hermes/.env".text = lib.concatLines (
            lib.mapAttrsToList (name: value: "${name}=${value}") cfg.managed.environment
          );
        };

        # HERMES_MANAGED=false lifts upstream's blanket refusal of config writes
        # (including .managed in interactive shells); /etc/hermes pins only the
        # declared keys. hermes update stays refused by its own /nix/store check
        environment.variables.HERMES_MANAGED = "false";

        # upstream's setup merges config.yaml as root and only chmods it, so a
        # fresh state dir leaves it root:root and the gateway cannot read it.
        # on first boot the user does not exist yet during activation; the
        # ExecStartPre below covers that boot
        system.activationScripts.hermes-agent-config-owner = lib.stringAfter [ "hermes-agent-setup" ] ''
          if ${pkgs.coreutils}/bin/id ${cfg.user} >/dev/null 2>&1; then
            ${pkgs.coreutils}/bin/chown ${cfg.user}:${cfg.group} ${stateDir}/.hermes/config.yaml
          fi
        '';

        # skills.external_dirs is read only from the agent's own config.yaml, never
        # the managed one, so declarative skills go into its skills dir as symlinks.
        # pruning old /nix/store symlinks keeps removals from leaving dangling links
        # without touching agent- or hub-installed skill directories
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
              # a store path's basename carries its hash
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

        # login shells as the hermes user (including `sudo -iu hermes` below)
        # get the writable venv and npm prefixes on PATH, matching the service.
        # the hermes user (the webapp terminal) runs the cli directly: its
        # service sets NoNewPrivileges, so sudo refuses there
        environment.loginShellInit = ''
          if [ "$(id -un)" = ${cfg.user} ]; then
            export NPM_CONFIG_PREFIX=${stateDir}/npm
            export VIRTUAL_ENV=${stateDir}/venv
            export PATH="${stateDir}/venv/bin:${stateDir}/npm/bin:$PATH"
          fi
        '';

        # -i, not -H: a login shell resets PATH to hermes' own profile. with the
        # caller's PATH the agent's packages are not found and unreadable /root
        # entries turn "command not found" into EACCES
        environment.interactiveShellInit = ''
          if [ "$(id -un)" != ${cfg.user} ]; then
            alias hermes='sudo -iu ${cfg.user} hermes'
          fi
        '';

        # what upstream's ubuntu container mode exists for: somewhere the agent
        # can pip/npm install at runtime
        systemd.tmpfiles.rules = [
          "d ${stateDir}/venv 0750 ${cfg.user} ${cfg.group} - -"
          "d ${stateDir}/npm 0750 ${cfg.user} ${cfg.group} - -"
          # opt out of seeding the bundled skill catalog; only hermes' essential skills get copied
          "f ${stateDir}/.hermes/.no-bundled-skills 0640 ${cfg.user} ${cfg.group} - -"
          "L+ ${soulTemplatesDir} - - - - ${soulTemplates}"
        ]
        ++ lib.optionals (cfg.soul != null) [
          "C ${stateDir}/.hermes/SOUL.md - - - - ${cfg.soul}"
          "z ${stateDir}/.hermes/SOUL.md 0644 ${cfg.user} ${cfg.group} -"
        ]
        ++ [
          # webapp/desktop ui preferences, seeded once: simple interface mode.
          # f never overwrites, so later changes from the webapp stay
          "f ${stateDir}/.hermes/ui-preferences.json 0660 ${cfg.user} ${cfg.group} - ${
            builtins.toJSON {
              version = 1;
              revision = 1;
              generation = "nix-seed";
              values."hermes.desktop.interfaceMode.v1" = "simple";
            }
          }"
        ];

        # bw has no server setting outside its own state, and only accepts a
        # new server while logged out; the login itself stays a one-time
        # `bw login` in the agent's terminal
        systemd.services.hermes-bitwarden-server =
          let
            server = "https://vault.${flake-self.domains.local}";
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
              # a first run prints "creating it instead" lines before the json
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
          # the venv symlinks its interpreter from the store; after a python
          # bump the old path is gone and site-packages target the wrong abi,
          # so rebuild instead of repairing in place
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

        # NPM_CONFIG_PREFIX and VIRTUAL_ENV only tell the installers where to
        # write; without their bin dirs on PATH the agent cannot run what it
        # installed, not even pip itself
        # no PAMName: a login session moves the agent into a session scope,
        # which is stopped with SIGTERM and SIGHUP. hermes has no SIGHUP handler
        # and died before its shutdown ran. lingering alone gives it the user
        # manager its cron scopes need
        systemd.services.hermes-agent = {
          # "+" runs as root
          serviceConfig.ExecStartPre = lib.mkBefore [
            "+${pkgs.coreutils}/bin/chown ${cfg.user}:${cfg.group} ${stateDir}/.hermes/config.yaml ${stateDir}/.hermes/skills"
            # hermes stages a plugin's desktop half by copying it; from the read-only
            # store the copy cannot take its marker, and the failed staging dir
            # cannot be removed either, so one leaks on every reconcile
            "+${pkgs.writeShellScript "hermes-desktop-plugins-staging-cleanup" ''
              # absent until hermes first installs a desktop plugin
              [ -d ${stateDir}/.hermes/desktop-plugins ] || exit 0
              ${pkgs.findutils}/bin/find ${stateDir}/.hermes/desktop-plugins -maxdepth 1 -name '.*.staging-*' \
                -exec ${pkgs.coreutils}/bin/chmod -R u+w {} + \
                -exec ${pkgs.coreutils}/bin/rm -rf {} +
            ''}"
            # providers.plugin_reload snapshots user model-provider plugins with
            # shutil.copytree (preserving mode 0555 from /nix/store) and then
            # os.rename, which fails with EACCES on a read-only directory. keep
            # a writable copy in plugins/model-providers/ and unstick any
            # read-only staging dirs leaked by earlier symlinked loads.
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

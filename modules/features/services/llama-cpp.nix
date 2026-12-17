{ config, ... }:
let
  rpcPort = 50052;
  serviceName = "llama-cpp";
  localHost = "${serviceName}.${config.flake.domains.local}";
  listenAddress = "127.0.0.1";
  listenPort = 18080;
  listenUrl = "http://${listenAddress}:${toString listenPort}";
in
{
  nixfiles.features.llamaCpp = {
    exports.grafana = [
      {
        dashboards = [
          {
            name = "llama-cpp";
            folder = "Machines";
            options.path = ./llama-cpp.dashboard.json;
          }
        ];
      }
    ];

    exports.homepage = [
      {
        "tools" = [
          {
            "llama.cpp" = {
              href = "https://${localHost}";
              icon = "sh-llama-cpp";
              description = "llm, ai chat";
              siteMonitor = "${listenUrl}/health";
            };
          }
        ];
      }
    ];

    exports.gatus = [
      {
        name = "llama.cpp";
        url = "https://${localHost}/health";
        enabled = true;
        alerts = [ { type = "matrix"; } ];
        interval = "5m";
        conditions = [ "[STATUS] == 200" ];
      }
    ];

    nixos =
      {
        config,
        flake-self,
        lib,
        pkgs,
        ...
      }:
      let
        startupModelAlias = "qwen4-35b-a3b-mtp";
        modelsDir = "/var/lib/llama-cpp-models";
        # pinned HF revisions prevent silent weight re-downloads on etag changes
        models = {
          "unsloth/Qwen4-35B-A3B-GGUF" = {
            rev = "3260a77d6f04ad2a5b227b1915b6a1d148140fad";
            files = {
              "UD-Q4_K_M/Qwen4-35B-A3B-UD-Q4_K_M-00001-of-00002.gguf" =
                "d37d19099ff3c2eebc58c0bea9e0919fb4a1a4697d61e6081660762489b5f433";
              # Q8_0 engram (~6% lower KLD than bundled IQ4_NL; streamed from disk via --ple + lazy-mode)
              "engram/Qwen4-35B-A3B-engram-Q8_0.gguf_file" =
                "0d6fdae2bf06db3dc0275cc307f147b2b4f74d0c1406f22713a6ee45ce4e31ec";
              "mmproj-F16.gguf" = "3805de49141d2695d7d399ec67766b9f9d9b5f7b00050c1f3e78b3793be77ac6";
            };
          };
          "LiquidAI/d1-2B-GGUF" = {
            rev = "e968f6575f0d4fad928312d7af15cad90fd365c0";
            files = {
              "d1-2B-Q8_0.gguf" = "073313d92b53b0ac8193db6e906cb3c78a98183d244b15b7b8f5426115c6738c";
              "mmproj-d1-2B-F16.gguf" = "c54d0c0cc66c7e5b6b516204cab556e41d1da9e9cd970245a57d7b509af68ab3";
            };
          };
          "Qwen/Qwen3-Embedding-0.6B-GGUF" = {
            rev = "370f27d7550e0def9b39c1f16d3fbaa13aa67728";
            files = {
              "Qwen3-Embedding-0.6B-Q8_0.gguf" =
                "06507c7b42688469c4e7298b0a1e16deff06caf291cf0a5b278c308249c3e439";
            };
          };
        };
        modelPath = repo: file: "${modelsDir}/${repo}/${file}";
        manifest = pkgs.writeText "llama-cpp-models.manifest" (
          lib.concatMapStrings (
            repo:
            lib.concatMapStrings (
              file: "${repo} ${file} ${models.${repo}.rev} ${models.${repo}.files.${file}}\n"
            ) (lib.attrNames models.${repo}.files)
          ) (lib.attrNames models)
        );
        keepList = pkgs.writeText "llama-cpp-models.keep" (
          lib.concatMapStrings (
            repo:
            lib.concatMapStrings (file: "${repo}/${file}\n${repo}/${file}.sha256\n") (
              lib.attrNames models.${repo}.files
            )
          ) (lib.attrNames models)
        );
      in
      {
        services.llama-cpp = {
          enable = true;
          package = pkgs.local.llama-cpp;
          settings = {
            host = listenAddress;
            port = listenPort;
            models-max = 2;
            models-preset = (pkgs.formats.ini { }).generate "llama-cpp-models-preset.ini" {
              "*" = {
                ctx-size = 32768;
                flash-attn = "on";
                cache-type-k = "q8_0";
                cache-type-v = "q8_0";
                load-mode = "none";
              };
              "unsloth/Qwen4-35B-A3B-GGUF:Q4_K_M" = {
                model = modelPath "unsloth/Qwen4-35B-A3B-GGUF" "UD-Q4_K_M/Qwen4-35B-A3B-UD-Q4_K_M-00001-of-00002.gguf";
                ple = modelPath "unsloth/Qwen4-35B-A3B-GGUF" "engram/Qwen4-35B-A3B-engram-Q8_0.gguf_file";
                mmproj = modelPath "unsloth/Qwen4-35B-A3B-GGUF" "mmproj-F16.gguf";
                mmproj-offload = false;
                image-min-tokens = 1024;
                alias = startupModelAlias;
                load-on-startup = true;
                # 2 slots sharing 122880; ubatch 2048 cuts pcie expert copies
                ctx-size = 122880;
                parallel = 2;
                kv-unified = true;
                # stream engram from disk; moe on cpu with 8300 MiB vram cache (~4 GiB free for stt/tts)
                load-mode = "mmap";
                lazy-mode = "on";
                cpu-moe = true;
                override-tensor = "per_layer_token_embd=CPU";
                fit = "off";
                n-gpu-layers = 999;
                moe-cache-mib = 8300;
                ubatch-size = 2048;
                temp = 1.0;
                top-p = 0.95;
                top-k = 20;
                min-p = 0.00;
                presence-penalty = 0.0;
                reasoning = "on";
                chat-template-kwargs = builtins.toJSON {
                  reasoning_effort = "low";
                  preserve_thinking = false;
                };
                spec-type = "draft-mtp";
                spec-draft-n-max = 2;
                spec-draft-sampling = "probabilistic";
              };
              "LiquidAI/d1-2B-GGUF:Q8_0" = {
                model = modelPath "LiquidAI/d1-2B-GGUF" "d1-2B-Q8_0.gguf";
                mmproj = modelPath "LiquidAI/d1-2B-GGUF" "mmproj-d1-2B-F16.gguf";
                alias = "d1";
                # runs on nixworker arc b50 via llamaCppRpcServer
                rpc = "${flake-self.hosts.nixworker.lan}:${toString rpcPort}";
                device = "RPC0";
                n-gpu-layers = 999;
                # d1 reads a question in one batch, so ubatch caps state plus media
                ctx-size = 8192;
                batch-size = 8192;
                ubatch-size = 8192;
                parallel = 1;
              };
              "Qwen/Qwen3-Embedding-0.6B-GGUF:Q8_0" = {
                model = modelPath "Qwen/Qwen3-Embedding-0.6B-GGUF" "Qwen3-Embedding-0.6B-Q8_0.gguf";
                alias = "qwen3-embedding-0.6b";
                embeddings = true;
                pooling = "last";
                rpc = "${flake-self.hosts.nixworker.lan}:${toString rpcPort}";
                device = "RPC0";
                n-gpu-layers = 999;
                # a pooled embedding needs its whole input in one ubatch
                ctx-size = 8192;
                batch-size = 8192;
                ubatch-size = 8192;
                parallel = 1;
              };
            };
          };
        };

        # d1 decodes video for /v1/systemone through ffprobe and ffmpeg
        systemd.services.llama-cpp.path = [ pkgs.ffmpeg-headless ];

        users.users.llama-cpp-models = {
          isSystemUser = true;
          group = "llama-cpp-models";
        };
        users.groups.llama-cpp-models = { };

        systemd.services.llama-cpp-models = {
          description = "download pinned llama.cpp models";
          wantedBy = [ "multi-user.target" ];
          after = [ "network-online.target" ];
          wants = [ "network-online.target" ];
          path = [ pkgs.curl ];
          serviceConfig = {
            Type = "exec";
            User = "llama-cpp-models";
            Group = "llama-cpp-models";
            StateDirectory = "llama-cpp-models";
            TimeoutStartSec = "infinity";
            NoNewPrivileges = true;
            CapabilityBoundingSet = "";
            ProtectSystem = "strict";
            ProtectHome = true;
            PrivateTmp = true;
            PrivateDevices = true;
            ProtectKernelTunables = true;
            ProtectKernelModules = true;
            ProtectControlGroups = true;
            RestrictAddressFamilies = [
              "AF_INET"
              "AF_INET6"
            ];
            RestrictNamespaces = true;
            RestrictRealtime = true;
            RestrictSUIDSGID = true;
            LockPersonality = true;
            SystemCallArchitectures = "native";
            SystemCallFilter = [
              "@system-service"
              "~@privileged"
            ];
          };
          script = ''
            while read -r repo file rev sha256; do
              dst="${modelsDir}/$repo/$file"
              stamp="$dst.sha256"
              if [ -e "$dst" ]; then
                if [ -e "$stamp" ] && [ "$(cat "$stamp")" = "$sha256" ]; then
                  continue
                fi
                if [ ! -e "$stamp" ] && echo "$sha256  $dst" | sha256sum -c --status -; then
                  printf '%s\n' "$sha256" > "$stamp"
                  continue
                fi
              fi
              mkdir -p "$(dirname "$dst")"

              curl --fail --location --retry 5 --retry-delay 10 --continue-at - \
                --output "$dst.part" "https://huggingface.co/$repo/resolve/$rev/$file"
              echo "$sha256  $dst.part" | sha256sum -c -
              mv "$dst.part" "$dst"
              printf '%s\n' "$sha256" > "$stamp"
            done < ${manifest}

            # prune models that left the manifest; .part files stay for resume
            find ${modelsDir} -type f ! -name '*.part' | while read -r f; do
              grep -qxF "''${f#${modelsDir}/}" ${keepList} || rm -v "$f"
            done
            find ${modelsDir} -type d -empty -delete
          '';
        };

        # keep /v1/* open to lan clients; gate web ui and model management behind tinyauth
        services.caddy.virtualHosts.${localHost}.extraConfig = ''
          @api path /v1/* /health
          handle @api {
            reverse_proxy ${listenUrl}
          }
          handle {
            ${lib.optionalString config.services.tinyauth.enable "import tinyauth"}
            reverse_proxy ${listenUrl}
          }
        '';

        services.tinyauth.settings = lib.mkIf config.services.tinyauth.enable {
          APPS_LLAMACPP_CONFIG_DOMAIN = localHost;
          APPS_LLAMACPP_OAUTH_GROUPS = "admin";
        };
      };
  };

  # exposes the arc gpu to the nixbox llama-cpp router over ggml rpc
  nixfiles.features.llamaCppRpcServer.nixos =
    {
      config,
      flake-self,
      pkgs,
      ...
    }:
    let
      package = pkgs.local.llama-cpp;
      listenAddress = flake-self.hosts.${config.networking.hostName}.lan;
    in
    {
      systemd.services.ggml-rpc-server = {
        description = "ggml rpc server for the llama-cpp router";
        wantedBy = [ "multi-user.target" ];
        after = [ "network-online.target" ];
        wants = [ "network-online.target" ];
        # only the intel icd, so the amd igpu is not exposed and the arc is Vulkan0
        environment = {
          VK_DRIVER_FILES = "/run/opengl-driver/share/vulkan/icd.d/intel_icd.x86_64.json";
          LLAMA_CACHE = "/var/cache/ggml-rpc-server";
          XDG_CACHE_HOME = "/var/cache/ggml-rpc-server";
        };
        serviceConfig = {
          ExecStart = "${package}/bin/ggml-rpc-server --host ${listenAddress} --port ${toString rpcPort} --device Vulkan0 --cache";
          DynamicUser = true;
          SupplementaryGroups = [ "render" ];
          CacheDirectory = "ggml-rpc-server";
          Restart = "on-failure";
          RestartSec = 5;

          CapabilityBoundingSet = "";
          DeviceAllow = [ "char-drm rw" ];
          DevicePolicy = "closed";
          LockPersonality = true;
          NoNewPrivileges = true;
          PrivateTmp = true;
          ProtectClock = true;
          ProtectControlGroups = true;
          ProtectHome = true;
          ProtectHostname = true;
          ProtectKernelLogs = true;
          ProtectKernelModules = true;
          ProtectKernelTunables = true;
          ProtectSystem = "strict";
          RestrictAddressFamilies = [
            "AF_INET"
            "AF_INET6"
            "AF_UNIX"
            "AF_NETLINK"
          ];
          RestrictNamespaces = true;
          RestrictRealtime = true;
          RestrictSUIDSGID = true;
          SystemCallArchitectures = "native";
          SystemCallFilter = [
            "@system-service"
            "~@privileged"
          ];
          UMask = "0077";
        };
      };

      # rpc has no authentication; only the router host may connect
      networking.firewall.extraInputRules = ''
        ip saddr ${flake-self.hosts.nixbox.lan} tcp dport ${toString rpcPort} accept
      '';
    };
}

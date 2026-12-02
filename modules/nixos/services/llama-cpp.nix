let
  rpcPort = 50052;
in
{
  flake.modules.nixos.llamaCpp =
    {
      config,
      flake-self,
      lib,
      pkgs,
      ...
    }:
    let
      serviceName = "llama-cpp";
      localHost = "${serviceName}.${flake-self.domains.local}";
      listenAddress = "127.0.0.1";
      listenPort = 18080;
      listenUrl = "http://${listenAddress}:${toString listenPort}";
      startupModelAlias = "qwen3.6-35b-a3b-mtp";
      modelsDir = "/var/lib/llama-cpp-models";
      # pinned to immutable HF revisions: resolve/main lets upstream re-upload
      # weights in place, and llama.cpp's etag check then silently re-downloads
      # the swapped file on the next model load
      models = {
        "unsloth/Qwen3.8-27B-GGUF" = {
          rev = "4ca720788d1e01f1bff70c033e0d0028fd02e502";
          files = {
            "Qwen3.8-27B-UD-Q4_K_M.gguf" = "322e194ff79741c7baa497c240f677f54b201b0efab44ca8e50f122b39123482";
            "MTP/mtp-Qwen3.8-27B-Q4_0.gguf" =
              "50d9ce5a6da381bbcfb31061cf73df94a90e6faf8efeddee379a9cb8f1501c6e";
            "mmproj-F16.gguf" = "cbb841a9ee0636b2ec172f5bb8df2ea8dfeb01e90fe7c6126581d662a0b4e43e";
          };
        };
        "unsloth/Qwen3.6-35B-A3B-MTP-GGUF" = {
          rev = "5bc3e238d916f48a861bac2f8a1990a0e9b7e98d";
          files = {
            "Qwen3.6-35B-A3B-UD-Q4_K_XL.gguf" =
              "55983c5a75a1ab969824077b3bb3de4146e82a9234072b48ad4e8f92ad3fe9f1";
            "Qwen3.6-35B-A3B-UD-Q6_K.gguf" = "49935b04ad883c2f3d4da61f65b609d447dad67d0b08453b90abb09a1bb35464";
            "mmproj-F16.gguf" = "71f3cbc1f7cc0f30d09d41cfa924c0060827ebc33bf15ace7e86661e856f0160";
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
          repo: lib.concatMapStrings (file: "${repo}/${file}\n") (lib.attrNames models.${repo}.files)
        ) (lib.attrNames models)
      );
    in
    {
      services.llama-cpp = {
        enable = true;
        package = pkgs.local.llama-cpp;
        openFirewall = false;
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
            "unsloth/Qwen3.8-27B-GGUF:Q4_K_M" = {
              model = modelPath "unsloth/Qwen3.8-27B-GGUF" "Qwen3.8-27B-UD-Q4_K_M.gguf";
              mmproj = modelPath "unsloth/Qwen3.8-27B-GGUF" "mmproj-F16.gguf";
              # vision is rare; encoding on the cpu frees vram for context
              mmproj-offload = false;
              spec-draft-model = modelPath "unsloth/Qwen3.8-27B-GGUF" "MTP/mtp-Qwen3.8-27B-Q4_0.gguf";
              alias = "qwen3.8-27b-mtp";
              # one slot per hermes instance, both drawing on the shared 90k
              ctx-size = 92160;
              parallel = 2;
              kv-unified = true;
              n-gpu-layers = 999;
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
            };
            "unsloth/Qwen3.6-35B-A3B-MTP-GGUF:Q4_K_XL" = {
              model = modelPath "unsloth/Qwen3.6-35B-A3B-MTP-GGUF" "Qwen3.6-35B-A3B-UD-Q4_K_XL.gguf";
              mmproj = modelPath "unsloth/Qwen3.6-35B-A3B-MTP-GGUF" "mmproj-F16.gguf";
              alias = startupModelAlias;
              load-on-startup = true;
              # 2 slots sharing 245760; kv is only unified by default when parallel is auto.
              # ubatch 2048 cuts per-chunk expert copies over pcie: +68% prompt speed
              ctx-size = 245760;
              parallel = 2;
              kv-unified = true;
              # every expert in ram, the most used ones cached in vram: +25% generation
              # over fit's 12 offloaded expert layers. the rest peaks at 9817/24467 MiB;
              # 6500 MiB (~16.0 GiB total) leaves ~8.0 GiB for resident stt-server (1.36 GiB),
              # resident bf16 tts-server (4.64 GiB + generation headroom), and embeddings
              cpu-moe = true;
              fit = "off";
              n-gpu-layers = 999;
              moe-cache-mib = 6500;
              ubatch-size = 2048;
              temp = 1.0;
              top-p = 0.95;
              top-k = 20;
              min-p = 0.00;
              reasoning = "on";
              chat-template-kwargs = builtins.toJSON {
                preserve_thinking = false;
              };
              spec-type = "draft-mtp";
              spec-draft-n-max = 2;
            };
            "unsloth/Qwen3.6-35B-A3B-MTP-GGUF:Q6_K" = {
              model = modelPath "unsloth/Qwen3.6-35B-A3B-MTP-GGUF" "Qwen3.6-35B-A3B-UD-Q6_K.gguf";
              mmproj = modelPath "unsloth/Qwen3.6-35B-A3B-MTP-GGUF" "mmproj-F16.gguf";
              alias = "qwen3.6-35b-a3b-q6k-mtp";
              # fit offloads 18 expert layers, peak 23068/24467 MiB with a 4k image
              ctx-size = 163840;
              parallel = 2;
              ubatch-size = 2048;
              temp = 1.0;
              top-p = 0.95;
              top-k = 20;
              min-p = 0.00;
              reasoning = "on";
              chat-template-kwargs = builtins.toJSON {
                preserve_thinking = false;
              };
              spec-type = "draft-mtp";
              spec-draft-n-max = 2;
            };
            "LiquidAI/d1-2B-GGUF:Q8_0" = {
              model = modelPath "LiquidAI/d1-2B-GGUF" "d1-2B-Q8_0.gguf";
              mmproj = modelPath "LiquidAI/d1-2B-GGUF" "mmproj-d1-2B-F16.gguf";
              alias = "d1";
              # decision model for /v1/systemone; runs on the arc b50 in nixworker
              # (llamaCppRpcServer), the child still opens a ~220 MiB cuda context here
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
              # silo embeds library items with it for recommendations; runs on
              # the arc b50 like d1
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
            [ -e "$dst" ] && continue
            mkdir -p "$(dirname "$dst")"

            curl --fail --location --retry 5 --retry-delay 10 --continue-at - \
              --output "$dst.part" "https://huggingface.co/$repo/resolve/$rev/$file"
            echo "$sha256  $dst.part" | sha256sum -c -
            mv "$dst.part" "$dst"
          done < ${manifest}

          # prune models that left the manifest; .part files stay for resume
          find ${modelsDir} -type f ! -name '*.part' | while read -r f; do
            grep -qxF "''${f#${modelsDir}/}" ${keepList} || rm -v "$f"
          done
          find ${modelsDir} -type d -empty -delete
        '';
      };

      services.homepage-dashboard.services = [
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

      services.gatus.settings.endpoints = [
        {
          name = "llama.cpp";
          url = "https://${localHost}/health";
          enabled = true;
          alerts = [ { type = "matrix"; } ];
          interval = "5m";
          conditions = [ "[STATUS] == 200" ];
        }
      ];

      services.grafana.provision.dashboards.settings.providers = [
        {
          name = "llama-cpp";
          folder = "Machines";
          options.path = ./llama-cpp.dashboard.json;
        }
      ];

      # the openai api stays open to lan clients (hermes calls /v1 from its vm);
      # the web ui and the model management routes (/models downloads, load,
      # unload) need an admin login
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

  # exposes the arc gpu to the nixbox llama-cpp router over ggml rpc
  flake.modules.nixos.llamaCppRpcServer =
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

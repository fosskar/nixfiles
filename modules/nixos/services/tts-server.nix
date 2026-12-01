{ config, ... }:
{
  # read through flake-self by consumers such as hermes-agent
  flake.ttsServer = {
    port = 8179;
    url = "http://127.0.0.1:${toString config.flake.ttsServer.port}";
    model = "omnivoice";
  };

  # openai-style multilingual text-to-speech on k2-fsa/OmniVoice (600+ languages)
  # running resident on nixbox's nvidia gpu in bf16 (~4.6 GiB vram)
  flake.modules.nixos.ttsServer =
    {
      flake-self,
      lib,
      options,
      pkgs,
      ...
    }:
    let
      inherit (flake-self.ttsServer) port;
      stateDir = "/var/lib/tts-server";
      # plain nixpkgs with cuda: matches stt-server so nixos-cuda cache hits
      cudaPkgs = import pkgs.path {
        inherit (pkgs.stdenv.hostPlatform) system;
        config = {
          allowUnfree = true;
          cudaSupport = true;
        };
      };
      omnivoice = cudaPkgs.python3Packages.buildPythonPackage {
        pname = "omnivoice";
        version = "0.2.1-unstable-2026-11-20";
        pyproject = true;
        src = pkgs.fetchFromGitHub {
          owner = "k2-fsa";
          repo = "OmniVoice";
          rev = "4d5ed0f0621507e8aebd4560bde316549e85c553";
          hash = "sha256-J8RAZ2ygy5ER5MguHP/vqc7QYnvdaCeXeMOHoDCA6Ts=";
        };
        build-system = [ cudaPkgs.python3Packages.hatchling ];
        # demo/training extras are unused by inference
        pythonRemoveDeps = [
          "gradio"
          "tensorboardx"
          "webdataset"
        ];
        dependencies = [
          cudaPkgs.python3Packages.torch
          cudaPkgs.python3Packages.torchaudio
          cudaPkgs.python3Packages.transformers
          cudaPkgs.python3Packages.accelerate
          cudaPkgs.python3Packages.pydub
          cudaPkgs.python3Packages.numpy
          cudaPkgs.python3Packages.soundfile
          cudaPkgs.python3Packages.librosa
        ];
        doCheck = false;
        pythonImportsCheck = [ "omnivoice" ];
      };
      server = cudaPkgs.writers.writePython3Bin "tts-server" {
        libraries = [
          omnivoice
          cudaPkgs.python3Packages.bitsandbytes
          cudaPkgs.python3Packages.fastapi
          cudaPkgs.python3Packages.pydantic
          cudaPkgs.python3Packages.soundfile
          cudaPkgs.python3Packages.uvicorn
        ];
      } (builtins.readFile ./tts-server.py);
    in
    {
      config = {
        users.groups.tts-server = { };
        users.users.tts-server = {
          isSystemUser = true;
          group = "tts-server";
          home = stateDir;
        };

        systemd.services.tts-server = {
          description = "OmniVoice text-to-speech server";
          wantedBy = [ "multi-user.target" ];
          after = [ "network-online.target" ];
          wants = [ "network-online.target" ];
          path = [ pkgs.ffmpeg-headless ];
          environment = {
            TTS_HOST = "127.0.0.1";
            TTS_PORT = toString port;
            TTS_MODEL = "k2-fsa/OmniVoice";
            # bf16 (~4.6 GiB) avoids 4-bit dequant overhead on every diffusion
            # step and stays resident alongside llama-cpp + stt-server
            TTS_QUANTIZATION = "bf16";
            TTS_NUM_STEPS = "20";
            TTS_IDLE_SECONDS = "0";
            PYTORCH_CUDA_ALLOC_CONF = "expandable_segments:True";
            TTS_VOICES_DIR = "${stateDir}/voices";
            TTS_UI_HTML = "${./tts-server.html}";
            HF_HOME = "${stateDir}/hf";
            HOME = stateDir;
          };
          serviceConfig = {
            ExecStart = lib.getExe server;
            User = "tts-server";
            Group = "tts-server";
            StateDirectory = [
              "tts-server"
              "tts-server/voices"
            ];
            StateDirectoryMode = "0750";
            # exits on idle to release the cuda context; systemd restarts clean
            Restart = "always";
            RestartSec = 1;

            CapabilityBoundingSet = "";
            DeviceAllow = [
              "char-nvidia-uvm"
              "char-nvidia-frontend"
              "char-nvidia-caps"
              "char-nvidiactl"
            ];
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

        # the hermes sandboxes reach nixbox only on :443
        services.caddy.virtualHosts."tts.${flake-self.domains.local}".extraConfig = ''
          reverse_proxy ${flake-self.ttsServer.url}
        '';

        services.gatus.settings.endpoints = [
          {
            name = "TTS Server";
            url = "${flake-self.ttsServer.url}/health";
            conditions = [ "[STATUS] == 200" ];
            enabled = true;
            alerts = [ { type = "matrix"; } ];
            interval = "5m";
          }
        ];

        services.homepage-dashboard.services = [
          {
            "llm" = [
              {
                "OmniVoice TTS" = {
                  href = "https://tts.${flake-self.domains.local}";
                  icon = "mdi-volume-high";
                  siteMonitor = "${flake-self.ttsServer.url}/health";
                };
              }
            ];
          }
        ];
      }
      // lib.optionalAttrs (options ? preservation) {
        preservation.preserveAt."/persist".directories = [
          {
            directory = stateDir;
            user = "tts-server";
            group = "tts-server";
          }
        ];
      };
    };
}

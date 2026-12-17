{ nixfiles, ... }:
{
  nixfiles.hosts.desktop = {
    lan = "192.168.10.100";

    profiles = [ nixfiles.profiles.workstation ];

    features = [
      nixfiles.features.btrfs
      nixfiles.features.preservation
      nixfiles.features.systemd-boot
      nixfiles.features.amd-cpu
      nixfiles.features.amd-gpu
      (nixfiles.features.tuned "ppd")
      nixfiles.features.deep-sleep
      nixfiles.features.podman
      nixfiles.features.betaflight
      nixfiles.features.wooting
      nixfiles.features.gaming
      nixfiles.features.noctalia
      nixfiles.features.noctalia-greeter
      nixfiles.features.yubikey-gpg-ssh
      nixfiles.features.yubikey-u2f
    ];

    nixos = {
      imports = [
        ./bluetooth.nix
        ./mouse-wakeup.nix
        ./networking.nix
      ];
    };

    users.simon = {
      features = [
        nixfiles.features.voice-assistant
        (nixfiles.features.herdr-core { machines = [ "workspace" ]; })
      ];

      homeManager =
        {
          lib,
          osConfig,
          pkgs,
          ...
        }:
        {
          imports = [ ./displays.nix ];

          home.packages = [
            pkgs.protonmail-bridge
            pkgs.teamspeak6-client
          ];

          # after noctalia.service (Type=notify), so the tray watcher exists when steam registers its icon
          systemd.user.services.steam = {
            Unit = {
              Description = "Steam";
              PartOf = [ "graphical-session.target" ];
              After = [
                "graphical-session.target"
                "noctalia.service"
              ];
            };
            Service.ExecStart = "${lib.getExe' osConfig.programs.steam.package "steam"} -silent";
            Install.WantedBy = [ "graphical-session.target" ];
          };
        };
    };
  };
}

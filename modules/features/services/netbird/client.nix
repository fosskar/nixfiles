{
  nixfiles.features.netbird-client.nixos =
    {
      config,
      lib,
      options,
      pkgs,
      ...
    }:
    {
      config = {
        services.netbird = {
          ui.enable = lib.mkDefault (lib.attrByPath [ "programs" "umbriel" "enable" ] false config);
          clients.default = {
            name = lib.mkDefault "netbird";
            interface = lib.mkDefault "wt0";
            hardened = lib.mkDefault false;
            openInternalFirewall = lib.mkDefault false;
            port = lib.mkDefault 51820;
            # repeat upstream defaults + "ygg" so ICE never picks dead 200::/7 yggdrasil candidates
            config.IFaceBlackList = [
              "wt0"
              "wt"
              "utun"
              "tun0"
              "zt"
              "ZeroTier"
              "wg"
              "ts"
              "Tailscale"
              "tailscale"
              "docker"
              "veth"
              "br-"
              "lo"
              "ygg"
            ];
            # netbird >=0.66 logs profile-manager warnings without HOME/XDG
            environment = {
              HOME = lib.mkDefault config.services.netbird.clients.default.dir.state;
              XDG_CONFIG_HOME = lib.mkDefault config.services.netbird.clients.default.dir.state;
              # no /etc/ssh/ssh_config.d/99-netbird.conf; `netbird ssh` keeps working
              NB_DISABLE_SSH_CONFIG = "true";
            };
          };
        };

        systemd.services.netbird.path = [ pkgs.shadow ];
        # upstream preStart only merges config.d into config.json on start
        systemd.services.netbird.restartTriggers = [
          config.environment.etc."netbird/config.d/50-nixos.json".source
        ];
        # upstream nixpkgs pre-start trips SC2034 (NB_* vars set for the daemon env)
        systemd.services.netbird.enableStrictShellChecks = false;

        systemd.services.netbird.serviceConfig =
          let
            sshEnabled = lib.attrByPath [
              "services"
              "netbird"
              "clients"
              "default"
              "config"
              "ServerSSHAllowed"
            ] true config;
          in
          lib.mkIf (!config.services.netbird.clients.default.hardened) {
            # daemon chmods socket 0666; restrict runtime dir to root + client group
            RuntimeDirectoryMode = "0750";
            Group = config.services.netbird.clients.default.user.group;
            PrivateTmp = true;
            ProtectSystem = "strict";
            ProtectHome = !sshEnabled;
            NoNewPrivileges = !sshEnabled;
            LockPersonality = true;
            ProtectClock = true;
            ProtectControlGroups = true;
            ProtectHostname = true;
            ProtectKernelLogs = true;
            ProtectKernelModules = true;
            RestrictRealtime = true;
            RestrictSUIDSGID = true;
            SystemCallArchitectures = "native";
            ReadWritePaths = [
              config.services.netbird.clients.default.dir.state
              config.services.netbird.clients.default.dir.runtime
            ]
            ++ lib.optionals sshEnabled [
              "/etc/ssh"
              "/home"
              "/var/lib/lastlog"
            ];
          };

        users.groups = lib.mapAttrs' (
          _name: client:
          lib.nameValuePair client.user.group { members = lib.mkAfter config.users.groups.wheel.members; }
        ) config.services.netbird.clients;

        # drop state.json guard so expired sessions can re-auth (script checks NeedsLogin)
        systemd.services.netbird-login = {
          unitConfig = {
            ConditionPathExists = lib.mkForce [ ];
            StartLimitIntervalSec = 0;
          };
          serviceConfig = {
            Restart = "on-failure";
            RestartSec = "10s";
          };
          environment = {
            HOME = config.services.netbird.clients.default.dir.state;
            XDG_CONFIG_HOME = config.services.netbird.clients.default.dir.state;
          };
        };
      }
      // lib.optionalAttrs (options ? preservation) {
        preservation.preserveAt."/persist".directories = lib.mapAttrsToList (
          _name: client:
          if client.hardened then
            {
              directory = client.dir.state;
              user = client.user.name;
              group = client.user.group;
            }
          else
            client.dir.state
        ) config.services.netbird.clients;
      };
    };
}

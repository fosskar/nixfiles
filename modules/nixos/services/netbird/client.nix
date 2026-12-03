{
  flake.modules.nixos.netbirdClient =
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
          # enable tray UI only on graphical clients (niri workstations);
          # headless servers don't need it
          ui.enable = lib.mkDefault (lib.attrByPath [ "programs" "niri" "enable" ] false config);
          clients.default = {
            name = lib.mkDefault "netbird";
            interface = lib.mkDefault "wt0";
            hardened = lib.mkDefault false;
            # nixos-fw never sees wt0 traffic (netbird prepends iifname wt0 accept)
            openInternalFirewall = lib.mkDefault false;
            port = lib.mkDefault 51820;
            # ICE must not gather yggdrasil addresses: netbird picked a
            # 200::/7 candidate pair for gateway<->nixbox, which carried no
            # wireguard handshake while still reporting "Connected P2P".
            # config.d merges by key, so upstream's defaults are repeated here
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
            # the daemon chmods its socket 0666 and serves rpcs such as `down` to
            # any caller; the runtime dir limits it to root and the client group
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

        # the login script already checks NeedsLogin status before acting,
        # so the state.json guard is unnecessary and prevents re-auth on expired sessions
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

{
  nixfiles.profiles.base.nixos =
    {
      config,
      lib,
      nixfiles,
      ...
    }:
    let
      host = nixfiles.hosts.${config.networking.hostName} or null;
      hasLan = host != null && host.lan != null;
      gatewayIp =
        if lib.hasPrefix "192.168.20." host.lan then
          nixfiles.hosts.router.srv
        else
          nixfiles.hosts.router.lan;
      nmProfile = if host.roaming then "home" else "lan";
    in
    lib.mkMerge [
      {
        networking = {
          # keep explicit so workstations (useNetworkd=false) don't fall back to dhcpcd
          dhcpcd.enable = lib.mkDefault false;
          nftables.enable = lib.mkDefault true;
        };

        systemd.services = lib.mkMerge (
          [
            {
              # avoid killing clan deploy ssh sessions on switch
              yggdrasil.restartIfChanged = false;
              p2p-ssh-iroh-iroh-ssh.restartIfChanged = false;

              # 1024 default hits EMFILE on lookup bursts, permanently disabling resolved's varlink listener
              systemd-resolved.serviceConfig.LimitNOFILE = 65536;
            }
          ]
          ++ lib.mapAttrsToList (_: client: {
            ${client.service.name}.restartIfChanged = false;
          }) config.services.netbird.clients
          ++ lib.mapAttrsToList (
            name: interface:
            {
              "wireguard-${name}".restartIfChanged = false;
            }
            # peer unit names mirror peerUnitServiceName in nixpkgs wireguard.nix
            // lib.listToAttrs (
              map (
                peer:
                let
                  refresh =
                    (
                      if peer.dynamicEndpointRefreshSeconds != null then
                        peer.dynamicEndpointRefreshSeconds
                      else
                        interface.dynamicEndpointRefreshSeconds
                    ) != 0;
                in
                lib.nameValuePair "wireguard-${name}-peer-${peer.name}${lib.optionalString refresh "-refresh"}" {
                  restartIfChanged = false;
                }
              ) interface.peers
            )
          ) config.networking.wireguard.interfaces
        );

        services.resolved = {
          enable = lib.mkDefault true;
          # srvos.server sets llmnr, but desktop doesn't - keep for both
          settings.Resolve.LLMNR = lib.mkDefault "false";
        };
      }

      # mkIf rather than optionalAttrs: the condition reads config.networking.hostName
      (lib.mkIf (hasLan && host.lanInterface != null) {
        # static lan nic below; facter would run dhcp on every other nic
        hardware.facter.detected.dhcp.enable = false;

        networking = {
          useDHCP = false;
          nameservers = [ gatewayIp ];
          defaultGateway = {
            address = gatewayIp;
            interface = host.lanInterface;
          };

          interfaces.${host.lanInterface} = {
            useDHCP = false;
            ipv4.addresses = [
              {
                address = host.lan;
                prefixLength = 24;
              }
            ];
          };
        };
      })

      (lib.mkIf (hasLan && host.lanInterface == null) {
        assertions = [
          {
            assertion = config.networking.networkmanager.enable;
            message = "nixfiles.hosts.${config.networking.hostName}: set `lanInterface` when `lan` is set without NetworkManager.";
          }
        ];

        networking.networkmanager.ensureProfiles.profiles =
          lib.mkIf config.networking.networkmanager.enable
            {
              ${nmProfile} = {
                connection =
                  if host.roaming then
                    {
                      # beat the dhcp profile nm generates from iwd's known network for the same ssid
                      autoconnect-priority = 10;
                    }
                  else
                    {
                      id = nmProfile;
                      type = "ethernet";
                      autoconnect = true;
                    };
                ipv4 = {
                  method = "manual";
                  address1 = "${host.lan}/24,${gatewayIp}";
                  dns = "${gatewayIp};";
                };
                ipv6.method = "auto";
              };
            };
      })
    ];
}

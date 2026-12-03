{
  flake.modules.nixos.base =
    { config, lib, ... }:
    {
      networking = {
        # srvos.common sets these via useNetworkd, which workstation/networkmanager
        # forces off; keep them explicitly so workstations don't fall back to dhcpcd
        dhcpcd.enable = lib.mkDefault false;
        nftables.enable = lib.mkDefault true;
      };

      systemd.services = lib.mkMerge (
        [
          {
            # clan deploys over these meshes and a restart kills the deploy's own ssh
            # session, so new versions only take effect after a manual restart or reboot
            yggdrasil.restartIfChanged = false;
            p2p-ssh-iroh-iroh-ssh.restartIfChanged = false;

            # resolved opens one udp socket per upstream transaction; a lookup burst
            # past the 1024 default hits EMFILE in accept4 and sd-event disables the
            # varlink listener for good, after which every nss lookup on the host
            # stalls until resolved restarts (sd-varlink.c connect_callback does not
            # treat EMFILE as retryable)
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
    };
}

{
  nixfiles.profiles.base.nixos =
    { config, lib, ... }:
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
    };
}

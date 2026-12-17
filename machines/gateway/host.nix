{ config, nixfiles, ... }:
let
  nbDomain = "nb.${config.flake.domains.public}";
in
{
  nixfiles.hosts.gateway = {
    wan = "138.201.155.21";
    wan6 = "2a01:4f8:c17:b207::1";

    profiles = [ nixfiles.profiles.server ];

    features = [
      nixfiles.features.btrfs
      nixfiles.features.preservation
      nixfiles.features.grub
      nixfiles.features.tunedVirtualGuest
      nixfiles.features.irohRelay
    ];

    exports = {
      homepage = [
        {
          "management" = [
            {
              "NetBird" = {
                href = "https://${nbDomain}";
                icon = "sh-netbird";
                description = "vpn, mesh";
                siteMonitor = "https://${nbDomain}";
              };
            }
          ];
        }
      ];

      gatus = [
        {
          name = "NetBird";
          url = "https://${nbDomain}";
          enabled = true;
          alerts = [ { type = "matrix"; } ];
          interval = "5m";
          conditions = [ "[STATUS] == 200" ];
        }
      ];
    };

    nixos =
      { inputs, lib, ... }:
      {
        imports = [
          inputs.srvos.nixosModules.hardware-hetzner-cloud
          ./networking.nix
        ];

        # no public sshd; reach via netbird (wt0), yggdrasil, or iroh-ssh
        services.openssh.openFirewall = false;
        networking.firewall.interfaces.ygg.allowedTCPPorts = [ 22 ];

        # hetzner vps: disable multicast; home peers connect on :6446 (6443 blocked by hetzner fw)
        services.yggdrasil = {
          openMulticastPort = lib.mkForce false;
          settings = {
            Listen = lib.mkForce [ "tls://[::]:6446" ];
            Peers = lib.mkForce [ ];
          };
        };
        services.resolved.settings.Resolve.MulticastDNS = "false";

        # drop clan-core's mDNS 5353 on enp1s0; block wt0 exit traffic to ygg and link-local/metadata
        networking.nftables.tables.gateway-edge = {
          family = "inet";
          content = ''
            chain input {
              type filter hook input priority filter - 1; policy accept;
              iifname "enp1s0" udp dport 5353 drop
            }
            chain prerouting {
              type filter hook prerouting priority filter; policy accept;
              iifname "wt0" fib daddr oifname "ygg" drop
              iifname "wt0" ip daddr 169.254.0.0/16 drop
              iifname "wt0" ip6 daddr fe80::/10 drop
            }
          '';
        };

        services.fwupd.enable = false;
        services.cloud-init.enable = false;

        nix.settings.keep-derivations = false;
      };
  };
}

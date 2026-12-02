{
  self,
  lib,
  nflib,
  inputs,
  ...
}:
{
  imports = [
    inputs.srvos.nixosModules.hardware-hetzner-cloud
    self.modules.nixos.grub
    self.modules.nixos.tunedVirtualGuest
  ]
  ++ (nflib.scanPaths ./. { });

  # srvos.hardware-hetzner-cloud sets: qemuGuest, grub /dev/sda, networkd
  # srvos.server sets: emergency mode suppression

  # sshd is not reachable from the internet; reach it via netbird (wt0
  # bypasses this firewall), yggdrasil, or p2p-ssh-iroh (loopback)
  services.openssh.openFirewall = false;
  networking.firewall.interfaces.ygg.allowedTCPPorts = [ 22 ];

  # no lan peers on a hetzner vps: stop yggdrasil and systemd-resolved from
  # opening or listening on multicast discovery ports. home peers connect
  # inbound over tls://...:6446 (hetzner fw drops 6443); clan-core's exported
  # peers are unreachable RFC1918 LAN IPs or hairpin *.nb names
  services.yggdrasil = {
    openMulticastPort = lib.mkForce false;
    settings = {
      Listen = lib.mkForce [ "tls://[::]:6446" ];
      Peers = lib.mkForce [ ];
    };
  };
  services.resolved.settings.Resolve.MulticastDNS = "false";

  # clan-core's recommended defaults still add udp 5353 to nixos-fw; drop it on
  # eth0. prerouting guards gateway's overlays and hetzner metadata against wt0
  # exit traffic (netbird prepends `iifname "wt0" accept` to input/forward)
  networking.nftables.tables.gateway-edge = {
    family = "inet";
    content = ''
      chain input {
        type filter hook input priority filter - 1; policy accept;
        iifname "eth0" udp dport 5353 drop
      }
      chain prerouting {
        type filter hook prerouting priority filter; policy accept;
        iifname "wt0" fib daddr oifname "ygg" drop
        iifname "wt0" ip daddr 169.254.0.0/16 drop
        iifname "wt0" ip6 daddr fe80::/10 drop
      }
    '';
  };

  # virtual machine has no firmware updates; disks, network, users, and ssh are
  # managed declaratively, so cloud-init is not needed after provisioning
  services.fwupd.enable = false;
  services.cloud-init.enable = false;

  # don't retain .drvs on this server (keep-outputs already defaults off) and
  # don't pull or trust unrelated third-party caches (gaming/cuda/etc.) on the edge
  nix.settings.keep-derivations = false;
  nixfiles.nix.thirdPartySubstituters = false;
}

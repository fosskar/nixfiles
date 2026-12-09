{
  flake.modules.nixos.workstation =
    { lib, config, ... }:
    {
      users.groups.networkmanager.members = lib.mkAfter config.users.groups.wheel.members;

      hardware.wirelessRegulatoryDatabase = true;

      # nm manages every nic; facter's per-interface useDHCP would add scripted
      # network-addresses-<if> units that fight it
      hardware.facter.detected.dhcp.enable = false;

      # resolve .local on trusted networks without advertising the workstation on public wifi
      services.resolved.settings.Resolve.MulticastDNS = "resolve";

      networking = {
        useDHCP = lib.mkDefault false;
        useNetworkd = lib.mkForce false;

        # primary dns servers (privacy-focused, non-us); fallbacks are below
        nameservers = [
          # mullvad swedish
          "194.242.2.2"
          "2a07:e340::2"
          # dns.sb germany
          "45.11.45.11"
          "185.222.222.222"
          "2a11::"
          "2a09::"
          # quad9 swiss
          "9.9.9.9"
          "149.112.112.112"
          "2620:fe::fe"
          "2620:fe::9"
        ];

        networkmanager = {
          enable = lib.mkDefault true;
          # declared profiles live in /run; keep hand-made ones out of /etc, in
          # the persisted state dir, so an immutable /etc can't lose them
          settings.keyfile.path = "/var/lib/NetworkManager/system-connections";
          # use systemd-resolved for DNS (enabled in base/network.nix)
          dns = lib.mkDefault "systemd-resolved";
          # nm drives autoconnect: with iwd's own autoconnect nm ignores
          # autoconnect-priority and attaches whatever profile it mirrored from
          # iwd's known network first, which races nm-ensure-profiles at boot
          settings.device."wifi.iwd.autoconnect" = false;
          # on workstations, let NM manage normal desktop interfaces incl ethernet
          # iwd backend with privacy defaults
          wifi = {
            backend = lib.mkDefault "iwd";
            macAddress = lib.mkDefault "random";
            powersave = lib.mkDefault true;
          };
        };

        # iwd settings
        wireless.iwd.settings = {
          Scan.DisablePeriodicScan = true;
          General = {
            AddressRandomization = "network";
            AddressRandomizationRange = "full";
            # keep ip config in NetworkManager so ensureProfiles can set static addresses
            EnableNetworkConfiguration = false;
            RoamRetryInterval = 15;
          };
        };
      };

      systemd.network.enable = lib.mkForce false;

      # used only when neither the primary servers nor the link's servers answer
      services.resolved.settings.Resolve.FallbackDNS = [
        # cloudflare
        "1.1.1.1"
        "1.0.0.1"
        "2606:4700:4700::1111"
        "2606:4700:4700::1001"
        # google
        "8.8.8.8"
        "8.8.4.4"
        "2001:4860:4860::8888"
        "2001:4860:4860::8844"
      ];
    };
}

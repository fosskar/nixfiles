{
  nixfiles.features.networkmanager.nixos =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    {
      users.groups.networkmanager.members = lib.mkAfter config.users.groups.wheel.members;

      environment.systemPackages = [ pkgs.iw ];

      hardware.wirelessRegulatoryDatabase = true;
      boot.extraModprobeConfig = ''
        options cfg80211 ieee80211_regdom=DE
      '';

      # avoid facter's per-interface DHCP units fighting NetworkManager
      hardware.facter.detected.dhcp.enable = false;

      # resolve .local on trusted networks without advertising the workstation on public wifi
      services.resolved.settings.Resolve.MulticastDNS = "resolve";

      networking = {
        useDHCP = lib.mkDefault false;
        useNetworkd = lib.mkForce false;

        nameservers = [
          # mullvad
          "194.242.2.2"
          "2a07:e340::2"
          # dns.sb
          "45.11.45.11"
          "185.222.222.222"
          "2a11::"
          "2a09::"
          # quad9
          "9.9.9.9"
          "149.112.112.112"
          "2620:fe::fe"
          "2620:fe::9"
        ];

        networkmanager = {
          enable = lib.mkDefault true;
          # keep manual profiles in /var/lib so an immutable /etc won't lose them
          settings.keyfile.path = "/var/lib/NetworkManager/system-connections";
          dns = lib.mkDefault "systemd-resolved";
          # let NM drive autoconnect so iwd doesn't race nm-ensure-profiles at boot
          settings.device."wifi.iwd.autoconnect" = lib.mkIf (
            config.networking.networkmanager.wifi.backend == "iwd"
          ) false;
          wifi = {
            backend = lib.mkDefault "iwd";
            macAddress = lib.mkDefault "random";
            powersave = lib.mkDefault true;
          };
        };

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

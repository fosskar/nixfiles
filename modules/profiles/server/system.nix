{
  nixfiles.profiles.server.nixos =
    { lib, ... }:
    {
      # nixos-facter enables bluetooth when hardware is detected (e.g. nixworker)
      hardware.facter.detected.bluetooth.enable = false;
      hardware.bluetooth.enable = lib.mkForce false;

      systemd = {
        targets = {
          sleep.enable = false;
          suspend.enable = false;
          hibernate.enable = false;
          hybrid-sleep.enable = false;
        };
        network.networks = {
          # clan sets multicastdns on these defaults without a match section
          "99-ethernet-default-dhcp".enable = lib.mkDefault false;
          "99-wireless-client-dhcp".enable = lib.mkDefault false;
        };
      };
    };
}

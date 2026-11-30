# 802.11r/k + usteer roaming only works when these match on every radio of every device
{
  config,
  lib,
  ...
}:
{
  options.roaming.radios = lib.mkOption {
    type = lib.types.attrsOf lib.types.str;
    default = { };
    description = "map of wifi-iface section name to radio device for the roaming main SSID";
  };

  config = {
    packages = [
      "usteer"
      "luci-app-usteer"
      "wpad-wolfssl"
    ];

    removePackages = [ "wpad-basic-wolfssl" ];

    # /etc/init.d/usteer reads network from the last usteer section, which is this one
    uci.settings.usteer.usteer = {
      _type = "usteer";
      network = "lan";
      roam_scan_snr = "-65";
      roam_trigger_snr = "-72";
      signal_diff_threshold = "8";
    };

    uci.settings.wireless = lib.mapAttrs (_: device: {
      _type = "wifi-iface";
      inherit device;
      network = "lan";
      mode = "ap";
      ssid = "@wifi_ssid_main@";
      key = "@wifi_password_main@";
      encryption = "sae-mixed";
      ieee80211r = "1";
      ft_over_ds = "0";
      mobility_domain = "4f57";
      ieee80211k = "1";
      bss_transition = "1";
    }) config.roaming.radios;
  };
}

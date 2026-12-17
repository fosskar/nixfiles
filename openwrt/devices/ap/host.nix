{
  nixfiles.hosts.ap = {
    class = "openwrt";
    clan = false;
    lan = "192.168.10.2";

    exports.homepage = host: [
      {
        "admin" = [
          {
            "OpenWrt AP" = {
              href = "https://${host.lan}";
              icon = "sh-openwrt";
              description = "wifi, access point";
            };
          }
        ];
      }
    ];
  };
}

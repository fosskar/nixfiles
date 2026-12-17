{
  nixfiles.hosts.router = {
    class = "openwrt";
    clan = false;
    lan = "192.168.10.1";
    srv = "192.168.20.1";

    exports.homepage = host: [
      {
        "admin" = [
          {
            "OpenWrt Router" = {
              href = "https://${host.lan}";
              icon = "sh-openwrt";
              description = "router, network";
            };
          }
          {
            "AdGuard Home" = {
              href = "http://${host.lan}:8080";
              icon = "sh-adguard-home";
              description = "dns, ad blocking";
            };
          }
        ];
      }
    ];
  };
}

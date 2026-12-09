{
  flake.modules.homeManager.mpris-proxy = _: {
    services.mpris-proxy.enable = true;
  };
}

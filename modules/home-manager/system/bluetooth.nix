{
  nixfiles.features.mpris-proxy.homeManager = _: {
    services.mpris-proxy.enable = true;
  };
}

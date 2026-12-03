{
  flake.modules.nixos.nostrRelay =
    let
      listenAddress = "0.0.0.0";
      listenPort = 7777;
    in
    {
      services.strfry = {
        enable = true;
        settings.relay = {
          bind = listenAddress;
          port = listenPort;
          info = {
            name = "personal relay";
            description = "personal nostr relay";
          };
          logging.invalidEvents = false;
        };
      };
    };
}

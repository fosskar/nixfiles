_: {
  flake.modules.nixos.hermesSignal =
    { lib, self, ... }:
    {
      imports = [ self.modules.nixos.signalCli ];

      services.hermes-agent.managed.settings.platforms.signal = {
        gateway_restart_notification = lib.mkDefault false;
        reply_to_mode = lib.mkDefault "off";
        typing_indicator = lib.mkDefault true;
      };

      services.hermes-agent.managed.environment = {
        # signal-cli.nix binds its http daemon to this loopback address
        SIGNAL_HTTP_URL = "http://127.0.0.1:18081";
        SIGNAL_ALLOW_ALL_USERS = "false";
      };
    };
}

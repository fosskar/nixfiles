_: {
  # upstream's default (full) package already ships the messaging dependency
  # group (python-telegram-bot); this module owns the telegram allowlist option
  flake.modules.nixos.hermesTelegram =
    { config, lib, ... }:
    let
      cfg = config.services.hermes-agent.telegram;
    in
    {
      options.services.hermes-agent.telegram.allowedUsers = lib.mkOption {
        type = lib.types.listOf lib.types.str;
        default = [ ];
        description = "numeric telegram user ids allowed to talk to the agent.";
      };

      config.services.hermes-agent.managed.environment.TELEGRAM_ALLOWED_USERS =
        lib.concatStringsSep "," cfg.allowedUsers;
    };
}

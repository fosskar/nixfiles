{ config, ... }:
{
  # shared smtp relay metadata; read via flake-self.smtp in service modules
  flake.smtp = {
    host = "smtp.mailbox.org";
    port = 587;
    from = "noreply@${config.flake.domains.local}";
  };

  flake.modules.nixos.smtp =
    { flake-self, ... }:
    let
      inherit (flake-self) smtp;
    in
    {
      config = {
        clan.core.vars.generators.smtp = {
          prompts.username.description = "mailbox smtp username";
          prompts.username.type = "line";
          prompts.password.description = "mailbox smtp email-app-password";
          prompts.password.type = "hidden";
          files.username.secret = true;
          files.password.secret = true;
          files."smtp-env".secret = true;
          script = ''
            USERNAME=$(cat "$prompts/username")
            PASSWORD=$(cat "$prompts/password")
            echo -n "$USERNAME" > "$out/username"
            echo -n "$PASSWORD" > "$out/password"
            cat > "$out/smtp-env" <<EOF
            SMTP_HOST=${smtp.host}
            SMTP_PORT=${toString smtp.port}
            SMTP_USER=$USERNAME
            SMTP_USERNAME=$USERNAME
            SMTP_FROM=${smtp.from}
            SMTP_PASSWORD=$PASSWORD
            EOF
          '';
        };
      };
    };
}

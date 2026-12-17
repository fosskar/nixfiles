{ nixfiles, ... }:
{
  nixfiles.features.msmtp.nixos =
    {
      config,
      pkgs,
      ...
    }:
    let
      smtp = nixfiles.features.smtp.meta;
      varsPath = config.clan.core.vars.generators.smtp;
    in
    {
      config = {
        programs.msmtp = {
          enable = true;
          setSendmail = true;
          accounts.default = {
            auth = true;
            tls = true;
            tls_starttls = true;
            inherit (smtp) host port from;
            # keep username out of /nix/store via msmtp eval
            eval = ''echo user "$(${pkgs.coreutils}/bin/cat ${varsPath.files.username.path})"'';
            passwordeval = "${pkgs.coreutils}/bin/cat ${varsPath.files.password.path}";
          };
        };
      };
    };
}

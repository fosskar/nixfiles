{
  nixfiles.features.fprint.nixos =
    { config, pkgs, ... }:
    {
      services.fprintd.enable = true;

      # flow: yubikey -> password -> fprint (greetd substacks login)
      security.pam.services.login = {
        fprintAuth = true;
        rules.auth.fprintd = {
          # relative to unix because autoOrderRules shifts built-in orders
          order = config.security.pam.services.login.rules.auth.unix.order + 10;
          control = "sufficient";
          modulePath = "${pkgs.fprintd}/lib/security/pam_fprintd.so";
        };
      };
    };
}

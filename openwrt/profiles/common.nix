# shared settings for all openwrt devices
{
  config,
  lib,
  self',
  flake-self,
  ...
}:
{
  options = {
    hostname = lib.mkOption {
      type = lib.types.str;
      description = "UCI system hostname";
    };

    beszelTokenSecret = lib.mkOption {
      type = lib.types.str;
      description = "sops key holding the beszel-agent token for this device";
    };

    beszelFingerprint = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      description = "pinned beszel-agent fingerprint so openwrt-diff stays clean";
    };
  };

  config = {
    authorizedKeys = [
      "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAID3AsDe157avF+iFa1TavZHwjDpugyePDqJ6gaRNzGIA openpgp:0xDA6712BE"
    ];

    rootPasswordSecret = "root_password";

    packages = [ "curl" ];

    externalPackages = [
      self'.packages.beszel-agent-openwrt.openwrtExternalPackage
    ];

    uci = {
      secrets.sops.files = [ ../devices/secrets.yaml ];

      exclusive = [
        "beszel-agent"
        "dropbear"
        "wireless"
      ];

      settings = {
        attendedsysupgrade.client = {
          _type = "client";
          advanced_mode = "1";
          login_check_for_upgrades = "1";
        };

        # key-only ssh; luci logs in with the root password separately
        dropbear.main = {
          _type = "dropbear";
          enable = "1";
          Port = "22";
          PasswordAuth = "off";
          RootPasswordAuth = "off";
        };

        beszel-agent.agent = {
          _type = "agent";
          enabled = "1";
          port = "45876";
          public_key = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIHN601z/tNqh+R7x9JaCDayBioT2aQs1tEGv0tOSF/wu";
          hub_url = "https://beszel.${flake-self.domains.local}";
          token = "@${config.beszelTokenSecret}@";
        }
        // lib.optionalAttrs (config.beszelFingerprint != null) {
          fingerprint = config.beszelFingerprint;
        };

        system.system = [
          {
            _type = "system";
            inherit (config) hostname;
            timezone = "CET-1CEST,M3.5.0,M10.5.0/3";
            zonename = "Europe/Berlin";
          }
        ];
      };
    };
  };
}

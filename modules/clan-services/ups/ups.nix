_: {
  flake.modules."clan.service".ups =
    let
      secondaryUser = "upsmon-secondary";

      passwordGenerator =
        { pkgs, ... }:
        {
          clan.core.vars.generators.ups = {
            share = true;
            files.password.secret = true;
            runtimeInputs = [ pkgs.openssl ];
            script = "openssl rand -hex 32 > $out/password";
          };
        };

      # nut 2.8.5 installs samples under etc/nut/, the nixpkgs module default still points at etc/
      schedulerRules =
        { config, ... }:
        {
          power.ups.schedulerRules = "${config.power.ups.package}/etc/nut/upssched.conf.sample";
        };
    in
    {
      manifest.name = "ups";
      manifest.description = "NUT UPS monitoring: usb-attached primary serving remote secondaries";
      manifest.readme = builtins.readFile ./README.md;
      manifest.constraints.roles.primary = {
        minMachines = 1;
        maxMachines = 1;
      };

      roles.primary = {
        description = "usb-attached UPS host: runs the driver, upsd and the primary upsmon";

        interface =
          { lib, ... }:
          {
            options = {
              upsName = lib.mkOption {
                type = lib.types.str;
                default = "eaton-ellipse";
                description = "NUT UPS identifier advertised by upsd and monitored by upsmon";
              };
              description = lib.mkOption {
                type = lib.types.str;
                default = "Eaton Ellipse PRO";
                description = "human-readable UPS model description";
              };
              driver = lib.mkOption {
                type = lib.types.str;
                default = "usbhid-ups";
                description = "NUT driver name";
              };
              vendorId = lib.mkOption {
                type = lib.types.nullOr lib.types.str;
                default = "0463";
                description = "USB vendor ID passed to the NUT driver (null omits)";
              };
              productId = lib.mkOption {
                type = lib.types.nullOr lib.types.str;
                default = "FFFF";
                description = "USB product ID passed to the NUT driver (null omits)";
              };
            };
          };

        perInstance =
          { settings, ... }:
          {
            nixosModule =
              {
                config,
                lib,
                pkgs,
                ...
              }:
              let
                inherit (settings) upsName;
              in
              {
                imports = [
                  passwordGenerator
                  schedulerRules
                ];

                # primary-only password so secondaries cannot issue FSD against the primary
                clan.core.vars.generators.ups-primary = {
                  files.password.secret = true;
                  runtimeInputs = [ pkgs.openssl ];
                  script = "openssl rand -hex 32 > $out/password";
                };

                # nut config files don't need to be world-readable; silences upsd
                # "world readable" warning. upsmon.conf and upsd.users already 0400.
                environment.etc = {
                  "nut/nut.conf".mode = lib.mkForce "0640";
                  "nut/ups.conf".mode = lib.mkForce "0640";
                  "nut/upsd.conf".mode = lib.mkForce "0640";
                  "nut/upssched.conf".mode = lib.mkForce "0640";
                };

                power.ups = {
                  enable = true;
                  mode = "netserver";

                  ups.${upsName} = {
                    inherit (settings) driver description;
                    port = "auto";
                    directives =
                      lib.optional (settings.vendorId != null) "vendorid = ${settings.vendorId}"
                      ++ lib.optional (settings.productId != null) "productid = ${settings.productId}";
                  };

                  users.upsmon = {
                    passwordFile = config.clan.core.vars.generators.ups-primary.files.password.path;
                    upsmon = "primary";
                  };

                  # remote secondaries authenticate as this user
                  users.${secondaryUser} = {
                    passwordFile = config.clan.core.vars.generators.ups.files.password.path;
                    upsmon = "secondary";
                  };

                  upsmon = {
                    enable = true;
                    monitor.${upsName} = {
                      user = "upsmon";
                      type = "primary";
                      powerValue = 1;
                      passwordFile = config.clan.core.vars.generators.ups-primary.files.password.path;
                      system = "${upsName}@localhost";
                    };
                  };

                  upsd = {
                    enable = true;
                    listen = [
                      # :: also covers the yggdrasil mesh addresses secondaries dial
                      { address = "::"; }
                      # telegraf inputs.upsd dials ipv4 loopback
                      { address = "127.0.0.1"; }
                    ];
                  };
                };

                # expose upsd to secondaries over the yggdrasil mesh only
                networking.firewall.interfaces.ygg.allowedTCPPorts = [ 3493 ];

                services.gatus.settings.endpoints = [
                  {
                    name = "UPS";
                    url = "tcp://${config.networking.hostName}.${config.clan.core.settings.domain}:3493";
                    enabled = true;
                    interval = "5m";
                    conditions = [ "[CONNECTED] == true" ];
                    alerts = [ { type = "matrix"; } ];
                  }
                ];

                services.grafana.provision = {
                  dashboards.settings.providers = [
                    {
                      name = "ups";
                      folder = "UPS";
                      options.path = ./ups.dashboard.json;
                    }
                  ];
                  alerting.rules.settings.groups = lib.importJSON ./ups.alerts.json;
                };

                systemd.services = {
                  upsdrv = {
                    after = lib.mkForce [ ];
                    before = [
                      "upsd.service"
                      "upsmon.service"
                    ];
                    unitConfig.StartLimitIntervalSec = 0;
                    serviceConfig = {
                      Restart = "on-failure";
                      RestartSec = "10s";
                    };
                  };

                  upsd = {
                    after = lib.mkForce [
                      "network.target"
                      "upsdrv.service"
                    ];
                    # wants, not requires: usb race can fail upsdrv; failed Requires start is never retried
                    wants = [ "upsdrv.service" ];
                    before = [ "upsmon.service" ];
                    # restart covers runtime crashes only (hence wants above)
                    unitConfig.StartLimitIntervalSec = 0;
                    serviceConfig = {
                      Restart = "on-failure";
                      RestartSec = "10s";
                    };
                  };

                  upsmon = {
                    after = lib.mkForce [
                      "network.target"
                      "upsd.service"
                    ];
                    requires = [ "upsd.service" ];
                  };
                };
              };
          };
      };

      roles.secondary = {
        description = "remote machine powered by the UPS: monitors the primary and shuts down on low battery";

        perInstance =
          { roles, ... }:
          {
            nixosModule =
              { config, lib, ... }:
              let
                primaryMachines = lib.attrNames (roles.primary.machines or { });
                primaryMachine =
                  if primaryMachines == [ ] then
                    throw "ups: secondary role requires a primary machine"
                  else
                    lib.head primaryMachines;
                primaryHost = "${primaryMachine}.${config.clan.core.settings.domain}";
                inherit (roles.primary.machines.${primaryMachine}.settings) upsName;
              in
              {
                imports = [
                  passwordGenerator
                  schedulerRules
                ];

                environment.etc = {
                  "nut/nut.conf".mode = lib.mkForce "0640";
                  # the module links it to /run/nut/upsd.users, which only upsd's
                  # prestart writes; a netclient runs no upsd
                  "nut/upsd.users".enable = false;
                };

                systemd.services.upsmon.after = [ "yggdrasil.service" ];

                power.ups = {
                  enable = true;
                  mode = "netclient";

                  upsmon = {
                    enable = true;
                    monitor.${upsName} = {
                      user = secondaryUser;
                      type = "secondary";
                      powerValue = 1;
                      passwordFile = config.clan.core.vars.generators.ups.files.password.path;
                      system = "${upsName}@${primaryHost}";
                    };
                  };
                };
              };
          };
      };
    };
}

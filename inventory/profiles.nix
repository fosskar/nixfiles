{
  inputs,
  config,
  ...
}:
{
  flake.clan.inventory.instances = {
    base-common = {
      module.name = "importer";
      roles.default = {
        tags = [ "nixos" ];
        extraModules = [
          inputs.srvos.nixosModules.common
          inputs.srvos.nixosModules.mixins-terminfo
          { srvos.flake = inputs.self; }
          config.flake.modules.nixos.base
          config.flake.modules.nixos.immutable
          config.flake.modules.nixos.securityFixes
          config.flake.modules.nixos.iets
        ];
      };
    };

    server-common = {
      module.name = "importer";
      roles.default = {
        tags = [ "server" ];
        extraModules = [
          inputs.srvos.nixosModules.server
          config.flake.modules.nixos.server
        ];
      };
    };

    workstation-common = {
      module.name = "importer";
      roles.default = {
        tags = [ "workstation" ];
        extraModules = [
          inputs.srvos.nixosModules.desktop
          config.flake.modules.nixos.homeManager
          config.flake.modules.nixos.workstation
          config.flake.modules.nixos.nixAccessTokens
          config.flake.modules.nixos.hcloud
          config.flake.modules.nixos.yubikey
          config.flake.modules.nixos.niri
          config.flake.modules.nixos.umbriel
          config.flake.modules.nixos.luciole
          config.flake.modules.nixos.tern
        ];
      };
    };

    laptop-common = {
      module.name = "importer";
      roles.default = {
        tags = [ "laptop" ];
        extraModules = [
          config.flake.modules.nixos.laptop
          config.flake.modules.nixos.logind
          config.flake.modules.nixos.tunedPpd
          config.flake.modules.nixos.upower
          config.flake.modules.nixos.fprint
          config.flake.modules.nixos.yubikeyLockOnRemove
        ];
      };
    };
  };
}

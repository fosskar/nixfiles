{
  self,
  inputs,
  config,
  ...
}:
{
  flake.clan = {
    inherit self;
    specialArgs = {
      inherit inputs;
      nflib = config.flake.lib;
      flake-self = self;
    };

    meta = {
      name = "nixfiles";
      domain = "s";
      description = "personal nix infrastructure";
    };

    vars.settings = {
      secretStore = "secret-bunker";
      secret-bunker = {
        host = "nixbox";
        adminName = "simon";
        adminMachines = {
          desktop = "simon";
          laptop = "simon";
          nixworker = "simon";
        };
      };
    };

    inventory.machines = {
      "nixbox" = {
        tags = [
          "server"
          "home"
        ];
      };

      "gateway" = {
        tags = [
          "server"
          "hetzner"
        ];
      };

      "laptop" = {
        tags = [
          "laptop"
          "home"
          "workstation"
        ];
      };

      "nixworker" = {
        tags = [
          "server"
          "home"
          "remote-builder"
        ];
      };

      "desktop" = {
        tags = [
          "workstation"
          "home"
        ];
      };

      "ha-green" = {
        tags = [
          "server"
          "home"
        ];
      };
    };
  };
}

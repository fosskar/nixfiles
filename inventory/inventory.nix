{
  self,
  inputs,
  ...
}:
{
  flake.clan = {
    inherit self;
    pkgsForSystem = system: self.pkgs.${system} or null;
    specialArgs = {
      inherit inputs;
      flake-self = self;
      inherit (self) nixfiles;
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

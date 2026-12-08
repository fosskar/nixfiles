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

    secrets.age.plugins = [
      "age-plugin-yubikey"
      # age-plugin-phone, not in nixpkgs
      "${self}#phonetpm"
    ];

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
      recipients.default = [
        "age1phone1q06sun56kfwj5fa52jtk4q74y4t0fw4fd7l722xuns06tzngnpfqucq2sdr"
        "age1yubikey1qv60kmnf4u6r09xxvgu8k4srgt9sq4fyh8vy65s77dce656srgadztwdl2r"
      ];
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

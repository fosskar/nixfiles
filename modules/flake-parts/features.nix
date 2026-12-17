{
  config,
  inputs,
  lib,
  self,
  ...
}:
let
  inherit (lib)
    attrNames
    attrValues
    concatMap
    elem
    filter
    filterAttrs
    foldl'
    hasPrefix
    isAttrs
    isFunction
    isString
    listToAttrs
    mapAttrs
    mkIf
    mkMerge
    mkOption
    optional
    optionals
    splitString
    types
    ;

  cfg = config.nixfiles;

  featureRefType = types.either types.str types.raw;

  exportChannelType = types.coercedTo (types.functionTo (types.listOf types.raw)) (fn: [ fn ]) (
    types.listOf types.raw
  );

  resolveFeatureRef =
    ref:
    if isString ref then
      cfg.features.${ref} or cfg.profiles.${ref}
        or (throw "nixfiles: unknown feature or profile '${ref}'")
    else if isAttrs ref && ref ? __name then
      if (ref.__kind or "feature") == "profile" then
        cfg.profiles.${ref.__name} or ref
      else
        cfg.features.${ref.__name} or ref
    else
      throw "nixfiles: invalid feature/profile reference (expected feature/profile attrset or name string)";

  # Topological DAG walk with diamond deduplication and explicit cycle detection.
  collectFeatures =
    roots:
    let
      step =
        visiting: acc: ref:
        let
          feat = resolveFeatureRef ref;
          uid = "${feat.__kind or "feature"}:${feat.__name}";
        in
        if elem uid visiting then
          throw "nixfiles: circular include '${lib.concatStringsSep " -> " (visiting ++ [ uid ])}'"
        else if acc.seen ? ${uid} then
          acc
        else
          let
            afterDeps = foldl' (step (visiting ++ [ uid ])) acc feat.includes;
          in
          {
            seen = afterDeps.seen // {
              ${uid} = true;
            };
            list = afterDeps.list ++ [ feat ];
          };
    in
    (foldl' (step [ ]) {
      seen = { };
      list = [ ];
    } roots).list;

  evalExportEntries =
    hostCtx: entries: concatMap (entry: if isFunction entry then entry hostCtx else [ entry ]) entries;

  hostContextFor = hostName: host: {
    name = hostName;
    inherit (host)
      system
      class
      clan
      roaming
      lan
      srv
      wan
      wan6
      ;
    address = if host.wan != null then host.wan else host.lan;
    domains = cfg.domains or { };
  };

  activeFeaturesForHost =
    host:
    let
      userRefs = concatMap (
        uName:
        (if cfg.users ? ${uName} then cfg.users.${uName}.profiles ++ cfg.users.${uName}.features else [ ])
        ++ host.users.${uName}.profiles
        ++ host.users.${uName}.features
      ) (attrNames host.users);
    in
    collectFeatures (host.profiles ++ host.features ++ userRefs);

  exportsForHost =
    hostName: host:
    let
      ctx = hostContextFor hostName host;
      feats = activeFeaturesForHost host;
      allChannels = lib.unique (concatMap (f: attrNames f.exports) feats ++ attrNames host.exports);
    in
    listToAttrs (
      map (channel: {
        name = channel;
        value =
          concatMap (f: evalExportEntries ctx (f.exports.${channel} or [ ])) feats
          ++ evalExportEntries ctx (host.exports.${channel} or [ ]);
      }) allChannels
    );

  # Embedded Home Manager bootstrap shared across NixOS/WSL/Darwin hosts that declare `users`.
  embeddedHomeManagerNixos =
    {
      config,
      pkgs,
      ...
    }:
    {
      key = "nixfiles:embedded-home-manager:nixos";
      imports = [
        inputs.home-manager.nixosModules.home-manager
      ];

      home-manager = {
        verbose = true;
        useGlobalPkgs = true;
        useUserPackages = true;
        backupCommand = lib.mkDefault (
          pkgs.writeShellScript "hm-backup" ''
            src="$1"
            ts="$(date +%Y%m%d%H%M%S)"
            dst="$src.hm.$ts"
            i=0
            while [ -e "$dst" ]; do
              i=$((i+1))
              dst="$src.hm.$ts.$i"
            done
            mv -- "$src" "$dst"
          ''
        );

        extraSpecialArgs = {
          inherit inputs self;
          flake-self = self;
          inherit (self) nixfiles;
        };

        sharedModules = [
          {
            key = "nixfiles:embedded-home-manager:shared-defaults";
            nix.package = lib.mkForce config.nix.package;
            programs.home-manager.enable = true;
            manual.manpages.enable = false;
          }
        ];
      };
    };

  embeddedHomeManagerDarwin =
    { config, ... }:
    {
      key = "nixfiles:embedded-home-manager:darwin";
      imports = optional (
        inputs.home-manager ? darwinModules
      ) inputs.home-manager.darwinModules.home-manager;

      home-manager = {
        verbose = true;
        useGlobalPkgs = true;
        useUserPackages = true;
        extraSpecialArgs = {
          inherit inputs self;
          flake-self = self;
          inherit (self) nixfiles;
        };
        sharedModules = [
          {
            key = "nixfiles:embedded-home-manager:shared-defaults";
            nix.package = lib.mkForce config.nix.package;
            programs.home-manager.enable = true;
            manual.manpages.enable = false;
          }
        ];
      };
    };

  compileFeatureSlice = class: feat: {
    key = "nixfiles:${feat.__kind or "feature"}:${feat.__name}:${class}";
    imports = [ feat.${class} ];
  };

  resolveHostUsersModule =
    host:
    let
      perUser = mapAttrs (
        uName: uCfg:
        let
          sharedUser = cfg.users.${uName} or null;
          hmFeatures = collectFeatures (
            optionals uCfg.receiveHostFeatures (host.profiles ++ host.features)
            ++ (if sharedUser != null then sharedUser.profiles ++ sharedUser.features else [ ])
            ++ uCfg.profiles
            ++ uCfg.features
          );
        in
        {
          imports =
            map (compileFeatureSlice "homeManager") hmFeatures
            ++ optional (sharedUser != null) sharedUser.homeManager
            ++ [ uCfg.homeManager ];
        }
      ) host.users;
    in
    {
      home-manager.users = perUser;
    };

  resolveHostModule =
    hostName: host:
    let
      osFeatures = activeFeaturesForHost host;
      hasUsers = host.users != { };
      nixosOrWsl = host.class == "nixos" || host.class == "wsl";
    in
    if host.class == "openwrt" || host.class == "device" then
      { }
    else if nixosOrWsl then
      {
        key = "nixfiles:host:${hostName}:${host.class}";
        imports =
          map (compileFeatureSlice "nixos") osFeatures
          ++ optionals (host.class == "wsl") (map (compileFeatureSlice "wsl") osFeatures)
          ++ [ host.nixos ]
          ++ optional (host.class == "wsl") host.wsl
          ++ optionals hasUsers [
            embeddedHomeManagerNixos
            (resolveHostUsersModule host)
          ];
      }
    else if host.class == "darwin" then
      {
        key = "nixfiles:host:${hostName}:darwin";
        imports =
          map (compileFeatureSlice "darwin") osFeatures
          ++ [ host.darwin ]
          ++ optionals hasUsers [
            embeddedHomeManagerDarwin
            (resolveHostUsersModule host)
          ];
      }
    else
      {
        key = "nixfiles:host:${hostName}:systemManager";
        imports = map (compileFeatureSlice "systemManager") osFeatures ++ [ host.systemManager ];
      };

  mkUnitType =
    kind:
    types.submodule (
      { name, ... }:
      {
        options = {
          __kind = mkOption {
            type = types.str;
            internal = true;
            readOnly = true;
            default = kind;
          };

          __name = mkOption {
            type = types.str;
            internal = true;
            readOnly = true;
            default = name;
          };

          includes = mkOption {
            type = types.listOf featureRefType;
            default = [ ];
            description = "Dependent features or profiles pulled in whenever this ${kind} is active.";
          };

          nixos = mkOption {
            type = types.deferredModule;
            default = { };
            description = "NixOS module slice for this ${kind}.";
          };

          darwin = mkOption {
            type = types.deferredModule;
            default = { };
            description = "nix-darwin module slice for this ${kind}.";
          };

          wsl = mkOption {
            type = types.deferredModule;
            default = { };
            description = "nixos-wsl module slice evaluated alongside `nixos` on WSL hosts.";
          };

          systemManager = mkOption {
            type = types.deferredModule;
            default = { };
            description = "system-manager module slice for non-NixOS Linux hosts.";
          };

          homeManager = mkOption {
            type = types.deferredModule;
            default = { };
            description = "Home Manager module slice for this ${kind}.";
          };

          exports = mkOption {
            type = types.attrsOf exportChannelType;
            default = { };
            description = "Cross-host export producers keyed by channel: pure data for `gatus`, `homepage`, and `grafana`, deferred NixOS modules for `authelia` and `caddy`.";
          };

          meta = mkOption {
            type = types.attrsOf types.raw;
            default = { };
            description = "Shared metadata published by this ${kind} (ports, URLs, models, palettes, souls, skills).";
          };
        };
      }
    );

  featureType = mkUnitType "feature";
  profileType = mkUnitType "profile";

  sharedUserType = types.submodule {
    options = {
      profiles = mkOption {
        type = types.listOf featureRefType;
        default = [ ];
        description = "Profiles included on every host or standalone home that references this user.";
      };

      features = mkOption {
        type = types.listOf featureRefType;
        default = [ ];
        description = "Features included on every host or standalone home that references this user.";
      };

      homeManager = mkOption {
        type = types.deferredModule;
        default = { };
        description = "Shared Home Manager module applied wherever this user is active.";
      };
    };
  };

  hostUserType = types.submodule {
    options = {
      profiles = mkOption {
        type = types.listOf featureRefType;
        default = [ ];
        description = "Per-host user profiles (their OS slices also apply to the enclosing host).";
      };

      features = mkOption {
        type = types.listOf featureRefType;
        default = [ ];
        description = "Per-host user features (their OS slices also apply to the enclosing host).";
      };

      homeManager = mkOption {
        type = types.deferredModule;
        default = { };
        description = "Per-host Home Manager overrides for this user.";
      };

      receiveHostFeatures = mkOption {
        type = types.bool;
        default = true;
        description = "Whether host-level features also route their `homeManager` slice to this user.";
      };
    };
  };

  hostType = types.submodule (
    { name, config, ... }:
    {
      options = {
        system = mkOption {
          type = types.str;
          default = "x86_64-linux";
        };

        class = mkOption {
          type = types.enum [
            "nixos"
            "darwin"
            "wsl"
            "systemManager"
            "openwrt"
            "device"
          ];
          default = "nixos";
        };

        clan = mkOption {
          type = types.bool;
          default = config.class == "nixos" || config.class == "darwin";
          description = "When true, hands `resolvedModule` to `flake.clan.machines.<name>`; when false, builds a standalone configuration output. `openwrt` and `device` hosts default to `clan = false` and carry only addresses and exports.";
        };

        roaming = mkOption {
          type = types.bool;
          default = false;
          description = "Whether this host roams outside the home LAN (excludes it from direct `nixfiles.lanAddress` dialing).";
        };

        lan = mkOption {
          type = types.nullOr types.str;
          default = null;
        };

        srv = mkOption {
          type = types.nullOr types.str;
          default = null;
        };

        wan = mkOption {
          type = types.nullOr types.str;
          default = null;
        };

        wan6 = mkOption {
          type = types.nullOr types.str;
          default = null;
        };

        profiles = mkOption {
          type = types.listOf featureRefType;
          default = [ ];
        };

        features = mkOption {
          type = types.listOf featureRefType;
          default = [ ];
        };

        nixos = mkOption {
          type = types.deferredModule;
          default = { };
        };

        darwin = mkOption {
          type = types.deferredModule;
          default = { };
        };

        wsl = mkOption {
          type = types.deferredModule;
          default = { };
        };

        systemManager = mkOption {
          type = types.deferredModule;
          default = { };
        };

        exports = mkOption {
          type = types.attrsOf exportChannelType;
          default = { };
        };

        users = mkOption {
          type = types.attrsOf hostUserType;
          default = { };
        };

        resolvedModule = mkOption {
          type = types.raw;
          internal = true;
          readOnly = true;
          default = resolveHostModule name config;
        };
      };
    }
  );

  homeType = types.submodule (
    { name, config, ... }:
    let
      defaultUser = lib.head (splitString "@" name);
      isDarwin = lib.hasSuffix "-darwin" config.system;
    in
    {
      options = {
        system = mkOption {
          type = types.str;
          default = "x86_64-linux";
        };

        user = mkOption {
          type = types.nullOr types.str;
          default = if cfg.users ? ${defaultUser} then defaultUser else null;
          description = "Optional `nixfiles.users.<user>` entry whose shared features and Home Manager config this standalone home inherits.";
        };

        username = mkOption {
          type = types.str;
          default = if config.user != null then config.user else defaultUser;
        };

        homeDirectory = mkOption {
          type = types.str;
          default = if isDarwin then "/Users/${config.username}" else "/home/${config.username}";
        };

        stateVersion = mkOption {
          type = types.str;
          default = "25.11";
        };

        profiles = mkOption {
          type = types.listOf featureRefType;
          default = [ ];
        };

        features = mkOption {
          type = types.listOf featureRefType;
          default = [ ];
        };

        homeManager = mkOption {
          type = types.deferredModule;
          default = { };
        };
      };
    }
  );

  machinesDir = ../../machines;
  machineHostImports =
    let
      entries = if builtins.pathExists machinesDir then builtins.readDir machinesDir else { };
      dirs = attrNames (filterAttrs (n: t: t == "directory" && !(hasPrefix "_" n)) entries);
      topFiles = attrNames (
        filterAttrs (n: t: t == "regular" && !(hasPrefix "_" n) && lib.hasSuffix ".nix" n) entries
      );
    in
    map (f: machinesDir + "/${f}") topFiles
    ++ filter builtins.pathExists (map (d: machinesDir + "/${d}/host.nix") dirs);

  openwrtDevicesDir = ../../openwrt/devices;
  openwrtHostImports =
    let
      entries = if builtins.pathExists openwrtDevicesDir then builtins.readDir openwrtDevicesDir else { };
      dirs = attrNames (filterAttrs (n: t: t == "directory" && !(hasPrefix "_" n)) entries);
    in
    filter builtins.pathExists (map (d: openwrtDevicesDir + "/${d}/host.nix") dirs);

  perHostExports = mapAttrs exportsForHost cfg.hosts;
  allExportChannels = lib.unique (concatMap attrNames (attrValues perHostExports));
  aggregatedExports = listToAttrs (
    map (channel: {
      name = channel;
      value = concatMap (hExports: hExports.${channel} or [ ]) (attrValues perHostExports);
    }) allExportChannels
  );

  standaloneHostsByClass =
    cls:
    filterAttrs (_: h: !h.clan && (h.class == cls || (cls == "nixos" && h.class == "wsl"))) cfg.hosts;

  pkgsForSystem = system: self.pkgs.${system} or inputs.nixpkgs.legacyPackages.${system};

  instantiateStandaloneNixos =
    name: host:
    let
      machineDir = machinesDir + "/${name}";
      facterReport = machineDir + "/facter.json";
      hardwareModules =
        filter builtins.pathExists [
          (machineDir + "/hardware-configuration.nix")
          (machineDir + "/disko.nix")
        ]
        ++ optional (builtins.pathExists facterReport) { hardware.facter.reportPath = facterReport; };
    in
    inputs.nixpkgs.lib.nixosSystem {
      specialArgs = {
        inherit inputs self;
        flake-self = self;
        inherit (self) nixfiles;
      };
      modules = [
        {
          nixpkgs.pkgs = lib.mkDefault (pkgsForSystem host.system);
          networking.hostName = lib.mkDefault name;
        }
        host.resolvedModule
      ]
      ++ hardwareModules;
    };

  instantiateStandaloneDarwin =
    name: host:
    let
      darwinSystem =
        inputs.nix-darwin.lib.darwinSystem
          or (throw "nixfiles.hosts.${name}: `class = \"darwin\"` with `clan = false` requires `inputs.nix-darwin`");
    in
    darwinSystem {
      specialArgs = {
        inherit inputs self;
        flake-self = self;
        inherit (self) nixfiles;
      };
      modules = [
        {
          nixpkgs.pkgs = lib.mkDefault (pkgsForSystem host.system);
          networking.hostName = lib.mkDefault name;
        }
        host.resolvedModule
      ];
    };

  instantiateStandaloneSystemManager =
    name: host:
    let
      makeSystemConfig =
        inputs.system-manager.lib.makeSystemConfig
          or (throw "nixfiles.hosts.${name}: `class = \"systemManager\"` requires `inputs.system-manager`");
    in
    makeSystemConfig {
      extraSpecialArgs = {
        inherit inputs self;
        flake-self = self;
        inherit (self) nixfiles;
      };
      modules = [
        { nixpkgs.hostPlatform = lib.mkDefault host.system; }
        host.resolvedModule
      ];
    };

  instantiateStandaloneHome =
    _name: home:
    let
      sharedUser = if home.user != null then cfg.users.${home.user} or null else null;
      hmFeatures = collectFeatures (
        (if sharedUser != null then sharedUser.profiles ++ sharedUser.features else [ ])
        ++ home.profiles
        ++ home.features
      );
    in
    inputs.home-manager.lib.homeManagerConfiguration {
      pkgs = pkgsForSystem home.system;
      extraSpecialArgs = {
        inherit inputs self;
        flake-self = self;
        inherit (self) nixfiles;
      };
      modules =
        map (compileFeatureSlice "homeManager") hmFeatures
        ++ optional (sharedUser != null) sharedUser.homeManager
        ++ [
          {
            key = "nixfiles:standalone-home:defaults";
            programs.home-manager.enable = true;
            manual.manpages.enable = false;
            home = {
              username = lib.mkDefault home.username;
              homeDirectory = lib.mkDefault home.homeDirectory;
              stateVersion = lib.mkDefault home.stateVersion;
            };
          }
          home.homeManager
        ];
    };
in
{
  imports = machineHostImports ++ openwrtHostImports;

  options.nixfiles = {
    profiles = mkOption {
      type = types.attrsOf profileType;
      default = { };
      description = "Cross-class host and user profile bundles (`base`, `server`, `workstation`, `laptop`, `workspace`).";
    };

    features = mkOption {
      type = types.attrsOf featureType;
      default = { };
      description = "Cross-class feature definitions (`nixos`, `darwin`, `wsl`, `systemManager`, `homeManager`, `includes`, `exports`).";
    };

    users = mkOption {
      type = types.attrsOf sharedUserType;
      default = { };
      description = "Shared user feature sets and Home Manager modules.";
    };

    hosts = mkOption {
      type = types.attrsOf hostType;
      default = { };
      description = "Host compositions and address records (`machines/*.nix`, `machines/*/host.nix`, `openwrt/devices/*/host.nix`).";
    };

    homes = mkOption {
      type = types.attrsOf homeType;
      default = { };
      description = "Standalone Home Manager targets (`flake.homeConfigurations.<name>`).";
    };

    exports = mkOption {
      type = types.attrsOf (types.listOf types.raw);
      readOnly = true;
      default = aggregatedExports;
      description = "Aggregated cross-host exports keyed by channel: pure data for `gatus`, `homepage`, and `grafana`, deferred NixOS modules for `authelia` and `caddy`.";
    };
  };

  config = mkMerge [
    {
      _module.args.nixfiles = cfg;

      flake.nixfiles = cfg;

      # Hand `clan = true` hosts to clan-core as per-machine deferredModules.
      flake.clan.machines = mapAttrs (_: host: host.resolvedModule) (
        filterAttrs (_: host: host.clan) cfg.hosts
      );

      # Instantiate `clan = false` NixOS/WSL and Darwin hosts directly.
      flake.nixosConfigurations = mapAttrs instantiateStandaloneNixos (standaloneHostsByClass "nixos");
    }
    (mkIf (standaloneHostsByClass "darwin" != { }) {
      flake.darwinConfigurations = mapAttrs instantiateStandaloneDarwin (standaloneHostsByClass "darwin");
    })
    (mkIf (standaloneHostsByClass "systemManager" != { }) {
      flake.systemConfigs = mapAttrs instantiateStandaloneSystemManager (
        standaloneHostsByClass "systemManager"
      );
    })
    (mkIf (cfg.homes != { }) {
      flake.homeConfigurations = mapAttrs instantiateStandaloneHome cfg.homes;
    })
  ];
}

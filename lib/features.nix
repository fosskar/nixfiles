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
    optionalAttrs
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
      else if (ref.__kind or "feature") == "feature" then
        cfg.features.${ref.__name} or ref
      else
        ref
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
            afterDeps = foldl' (step (visiting ++ [ uid ])) acc (feat.includes ++ (feat.features or [ ]));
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
      lanInterface
      srv
      wan
      wan6
      ;
  };

  activeFeaturesForHost =
    host:
    let
      userRefs = concatMap (
        uName: optionals (cfg.users ? ${uName}) [ cfg.users.${uName} ] ++ host.users.${uName}.features
      ) (attrNames host.users);
    in
    collectFeatures (host.features ++ userRefs);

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

  commonSpecialArgs = {
    inherit inputs self;
    nixfiles = cfg;
  };

  # Embedded Home Manager bootstrap shared across NixOS/WSL/Darwin hosts that declare `users`.
  mkEmbeddedHomeManager =
    isDarwin:
    { config, pkgs, ... }:
    {
      key = "nixfiles:embedded-home-manager:${if isDarwin then "darwin" else "nixos"}";
      imports =
        if isDarwin then
          optional (inputs.home-manager ? darwinModules) inputs.home-manager.darwinModules.home-manager
        else
          [ inputs.home-manager.nixosModules.home-manager ];

      home-manager = {
        verbose = true;
        useGlobalPkgs = true;
        useUserPackages = true;
        extraSpecialArgs = commonSpecialArgs;
        sharedModules = [
          {
            key = "nixfiles:embedded-home-manager:shared-defaults";
            nix.package = lib.mkForce config.nix.package;
            programs.home-manager.enable = true;
            manual.manpages.enable = false;
          }
        ];
      }
      // optionalAttrs (!isDarwin) {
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
      };
    };

  reservedUnitAttrs = {
    __kind = true;
    __name = true;
    __functor = true;
    nixos = true;
    darwin = true;
    wsl = true;
    systemManager = true;
    homeManager = true;
    includes = true;
    features = true;
    exports = true;
    meta = true;
    optionPaths = true;
    configure = true;
  };

  # freeform sub-units (`nixfiles.users.simon.workstation`) are the only non-reserved attrs
  subUnitsOf =
    u:
    let
      children = attrValues (
        filterAttrs (k: v: !(reservedUnitAttrs ? ${k}) && isAttrs v && v ? __kind) u
      );
    in
    [ u ] ++ concatMap subUnitsOf children;

  allDeclaredUnits = concatMap subUnitsOf (
    attrValues cfg.features ++ attrValues cfg.profiles ++ attrValues cfg.users
  );

  unitId = u: "${u.__kind or "feature"}:${u.__name}";

  inactiveSinksModules =
    class: activeUnits:
    let
      activeSet = listToAttrs (
        map (u: {
          name = unitId u;
          value = true;
        }) activeUnits
      );
      inactive = filter (u: !(activeSet ? ${unitId u})) allDeclaredUnits;
      paths = lib.unique (concatMap (u: u.optionPaths.${class} or [ ]) inactive);
    in
    map (p: {
      key = "nixfiles:sink:${class}:${p}";
      options = lib.setAttrByPath (splitString "." p) (lib.mkSinkUndeclaredOptions { });
    }) paths;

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
            optionals uCfg.receiveHostFeatures host.features
            ++ optionals (sharedUser != null) [ sharedUser ]
            ++ uCfg.features
          );
        in
        {
          imports =
            map (compileFeatureSlice "homeManager") hmFeatures
            ++ [ uCfg.homeManager ]
            ++ inactiveSinksModules "homeManager" hmFeatures;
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
            (mkEmbeddedHomeManager false)
            (resolveHostUsersModule host)
          ]
          ++ inactiveSinksModules "nixos" osFeatures;
      }
    else if host.class == "darwin" then
      {
        key = "nixfiles:host:${hostName}:darwin";
        imports =
          map (compileFeatureSlice "darwin") osFeatures
          ++ [ host.darwin ]
          ++ optionals hasUsers [
            (mkEmbeddedHomeManager true)
            (resolveHostUsersModule host)
          ]
          ++ inactiveSinksModules "darwin" osFeatures;
      }
    else
      {
        key = "nixfiles:host:${hostName}:systemManager";
        imports =
          map (compileFeatureSlice "systemManager") osFeatures
          ++ [ host.systemManager ]
          ++ inactiveSinksModules "systemManager" osFeatures;
      };

  refListOption =
    description:
    mkOption {
      type = types.listOf featureRefType;
      default = [ ];
      inherit description;
    };

  deferredOption =
    description:
    mkOption {
      type = types.deferredModule;
      default = { };
      inherit description;
    };

  exportsOption =
    description:
    mkOption {
      type = types.attrsOf exportChannelType;
      default = { };
      inherit description;
    };

  nullableStrOption = mkOption {
    type = types.nullOr types.str;
    default = null;
  };

  systemOption = mkOption {
    type = types.str;
    default = "x86_64-linux";
  };

  osSliceOptions = kindDesc: {
    nixos = deferredOption "NixOS module slice for this ${kindDesc}.";
    darwin = deferredOption "nix-darwin module slice for this ${kindDesc}.";
    wsl = deferredOption "nixos-wsl module slice evaluated alongside `nixos` on WSL hosts.";
    systemManager = deferredOption "system-manager module slice for non-NixOS Linux hosts.";
  };

  unitSelectionOptions = kindDesc: {
    features = refListOption "Features, profiles, and sub-features active for this ${kindDesc}.";
    homeManager = deferredOption "Home Manager module for this ${kindDesc}.";
  };

  mkUnitOptions =
    kind: name: config:
    osSliceOptions kind
    // {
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

      includes = refListOption "Dependent features or profiles pulled in whenever this ${kind} is active.";

      features = refListOption "Dependent features or profiles pulled in whenever this ${kind} is active (alias merged with `includes`).";

      homeManager = deferredOption "Home Manager module slice for this ${kind}.";

      exports = exportsOption "Cross-host export producers keyed by channel: pure data for `gatus`, `homepage`, and `grafana`, deferred NixOS modules for `authelia` and `caddy`.";

      meta = mkOption {
        type = types.attrsOf types.raw;
        default = { };
        description = "Shared metadata published by this ${kind} (ports, URLs, models, palettes, souls, skills).";
      };

      optionPaths = mkOption {
        type = types.submodule {
          options = {
            nixos = mkOption {
              type = types.listOf types.str;
              default = [ ];
              description = "Dot-separated NixOS option roots owned by this ${kind}; replaced with a no-op sink when inactive.";
            };
            darwin = mkOption {
              type = types.listOf types.str;
              default = [ ];
              description = "Dot-separated nix-darwin option roots owned by this ${kind}; replaced with a no-op sink when inactive.";
            };
            systemManager = mkOption {
              type = types.listOf types.str;
              default = [ ];
              description = "Dot-separated system-manager option roots owned by this ${kind}; replaced with a no-op sink when inactive.";
            };
            homeManager = mkOption {
              type = types.listOf types.str;
              default = [ ];
              description = "Dot-separated Home Manager option roots owned by this ${kind}; replaced with a no-op sink when inactive.";
            };
          };
        };
        default = { };
        description = "External option roots declared by this ${kind} so other features can set them without `options ?` guards.";
      };

      configure = mkOption {
        type = types.nullOr (types.functionTo types.attrs);
        default = null;
        description = "Optional function accepting feature arguments (`(nixfiles.features.<name> arg)`), returning an inline slice record (`nixos`, `homeManager`, `exports`, `includes`, ...).";
      };

      __functor = mkOption {
        type = types.raw;
        internal = true;
        readOnly = true;
        default =
          unitSelf: arg:
          if config.configure == null then
            throw "nixfiles.${kind}s.${name}: does not accept arguments (define `configure` on it first)"
          else
            let
              configured = config.configure arg;
              argTag =
                if isString arg then
                  arg
                else
                  let
                    jsonTry = builtins.tryEval (builtins.toJSON arg);
                  in
                  if jsonTry.success then
                    builtins.substring 0 12 (builtins.hashString "sha256" jsonTry.value)
                  else
                    "call";
            in
            {
              __kind = kind;
              __name = "${name}:${argTag}";
              includes = [ unitSelf ] ++ (configured.includes or [ ]);
              nixos = configured.nixos or { };
              darwin = configured.darwin or { };
              wsl = configured.wsl or { };
              systemManager = configured.systemManager or { };
              homeManager = configured.homeManager or { };
              exports = mapAttrs (_: v: if isFunction v then [ v ] else v) (configured.exports or { });
              meta = configured.meta or { };
              optionPaths = { };
            };
      };
    };

  mkUnitType =
    kind:
    types.submodule (
      { name, config, ... }:
      {
        freeformType = types.attrsOf (mkUnitType "${kind}:${name}");
        options = mkUnitOptions kind name config;
      }
    );

  featureType = mkUnitType "feature";
  profileType = mkUnitType "profile";
  userType = mkUnitType "user";

  hostUserType = types.submodule {
    options = unitSelectionOptions "user on this host" // {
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
      options = osSliceOptions "host" // {
        system = systemOption;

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

        lan = nullableStrOption;
        lanInterface = mkOption {
          type = types.nullOr types.str;
          default = null;
          description = "Physical interface carrying `lan` on non-NetworkManager hosts (for example `\"enp36s0f0np0\"`).";
        };
        srv = nullableStrOption;
        wan = nullableStrOption;
        wan6 = nullableStrOption;

        features = refListOption "Features and profiles active on this host.";

        exports = exportsOption "Host-level export producers keyed by channel, merged with those of the host's active features.";

        users = mkOption {
          type = types.attrsOf hostUserType;
          default = { };
          description = "Per-host users; the OS slices of their profiles and features also apply to the host.";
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
      options = unitSelectionOptions "standalone home" // {
        system = systemOption;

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
      };
    }
  );

  machinesDir = ../machines;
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

  openwrtDevicesDir = ../openwrt/devices;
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
      specialArgs = commonSpecialArgs;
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
      specialArgs = commonSpecialArgs;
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
      extraSpecialArgs = commonSpecialArgs;
      modules = [
        { nixpkgs.hostPlatform = lib.mkDefault host.system; }
        host.resolvedModule
      ];
    };

  instantiateStandaloneHome =
    _name: home:
    let
      sharedUser = if home.user != null then cfg.users.${home.user} or null else null;
      hmFeatures = collectFeatures (optionals (sharedUser != null) [ sharedUser ] ++ home.features);
    in
    inputs.home-manager.lib.homeManagerConfiguration {
      pkgs = pkgsForSystem home.system;
      extraSpecialArgs = commonSpecialArgs;
      modules =
        map (compileFeatureSlice "homeManager") hmFeatures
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
        ]
        ++ inactiveSinksModules "homeManager" hmFeatures;
    };
in
{
  imports = machineHostImports ++ openwrtHostImports;

  options.nixfiles = {
    profiles = mkOption {
      type = types.attrsOf profileType;
      default = { };
      description = "Cross-class machine profile bundles (`base`, `server`, `workstation`, `laptop`).";
    };

    features = mkOption {
      type = types.attrsOf featureType;
      default = { };
      description = "Cross-class feature definitions (`nixos`, `darwin`, `wsl`, `systemManager`, `homeManager`, `includes`, `exports`).";
    };

    users = mkOption {
      type = types.attrsOf userType;
      default = { };
      description = "Shared user identities, slices, feature sets, and nested per-user sub-units such as `workstation` or `workspace` (`modules/users/`).";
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

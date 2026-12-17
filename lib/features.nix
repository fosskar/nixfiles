{
  config,
  inputs,
  lib,
  self,
  ...
}:
let
  inherit (lib)
    all
    any
    attrNames
    attrValues
    concatLists
    concatMap
    concatMapStringsSep
    concatStringsSep
    elem
    filter
    filterAttrs
    foldl'
    hasPrefix
    head
    isAttrs
    isFunction
    length
    listToAttrs
    mapAttrs
    mkIf
    mkMerge
    mkOption
    mkOverride
    optional
    optionalAttrs
    optionals
    splitString
    tail
    types
    unique
    ;

  cfg = config.nixfiles;

  exportChannelType = types.coercedTo (types.functionTo (types.listOf types.raw)) (fn: [ fn ]) (
    types.listOf types.raw
  );

  reservedUnitAttrs = {
    __kind = true;
    __name = true;
    _module = true;
    nixos = true;
    darwin = true;
    wsl = true;
    systemManager = true;
    homeManager = true;
    hjem = true;
    includes = true;
    features = true;
    profile = true;
    ports = true;
    exports = true;
    meta = true;
    optionPaths = true;
    configure = true;
  };

  # freeform sub-units (`nixfiles.features.gaming.steam`, `nixfiles.users.simon.workstation`)
  childUnitsOf = u: filterAttrs (k: v: !(reservedUnitAttrs ? ${k}) && isAttrs v && v ? __kind) u;

  subUnitsOf = u: [ u ] ++ concatMap subUnitsOf (attrValues (childUnitsOf u));

  allDeclaredUnits = concatMap subUnitsOf (
    attrValues cfg.features ++ attrValues cfg.profiles ++ attrValues cfg.users
  );

  # configured units carry `__arg` so two selections passing different arguments fail loudly
  unitId = u: "${u.__kind}:${u.__name}";

  # `feature:gaming` + `steam` -> `gaming.steam`
  unitLabel = u: concatStringsSep "." (tail (splitString ":" u.__kind) ++ [ (u.__base or u.__name) ]);

  describeUnit = u: "${head (splitString ":" u.__kind)} '${unitLabel u}'";

  # selection shape: `bool` (plain), `scalar` (`configure = arg: ...`), `attrs` (formals or sub-features)
  unitShape =
    u:
    let
      children = childUnitsOf u;
      hasConfigure = u.configure != null;
      # lib.functionArgs reads `__functionArgs` that `types.functionTo` keeps on the merged functor
      fnArgs = if hasConfigure then lib.functionArgs u.configure else { };
    in
    {
      inherit children hasConfigure fnArgs;
      kind =
        if (hasConfigure && fnArgs != { }) || children != { } then
          "attrs"
        else if hasConfigure then
          "scalar"
        else
          "bool";
    };

  unsetSentinel = {
    __unset = true;
  };
  isUnset = v: isAttrs v && (v.__unset or false);

  # nixd 2.9.4 only descends into options whose type is named `submodule`
  nixdVisible =
    t:
    t
    // {
      name = "submodule";
      substSubModules = m: nixdVisible (t.substSubModules m);
    };

  mkSelectionOption =
    path: u:
    let
      s = unitShape u;
      dname = concatStringsSep "." path;
      clashes = filter (k: k == "enable" || s.children ? ${k}) (attrNames s.fnArgs);
      submod = types.submodule (
        { config, options, ... }:
        let
          setArgs = filterAttrs (_: v: !(isUnset v)) (mapAttrs (aName: _: config.${aName}) s.fnArgs);
        in
        {
          options = {
            enable = mkOption {
              type = types.bool;
              default = setArgs != { };
              description = "Enable feature `${dname}`; defaults to true once a `configure` argument is set.";
            };
            # include walking skips sub-features disabled at least as strongly as the parent is enabled
            __prio = mkOption {
              type = types.raw;
              internal = true;
              readOnly = true;
              default = {
                enable = options.enable.highestPrio;
              }
              // mapAttrs (cName: _: options.${cName}.highestPrio) s.children;
            };
          }
          // mapAttrs (
            aName: hasDefault:
            mkOption {
              type = types.raw;
              default = unsetSentinel;
              description = "Argument `${aName}` passed to `configure` of feature `${dname}`${
                if hasDefault then "." else " (required)."
              }";
            }
          ) s.fnArgs
          // mapAttrs (cName: c: mkSelectionOption (path ++ [ cName ]) c) s.children;
        }
      );
    in
    if s.kind == "bool" then
      mkOption {
        type = types.bool;
        default = false;
        description = "Enable feature `${dname}`.";
      }
    else if s.kind == "scalar" then
      mkOption {
        type = types.either types.bool types.raw;
        default = false;
        description = "Enable or configure feature `${dname}` (`true`, or the argument passed to its `configure`).";
      }
    else if clashes != [ ] then
      throw "nixfiles.features.${dname}: `configure` argument(s) ${
        concatMapStringsSep ", " (k: "'${k}'") clashes
      } clash with `enable` or a sub-feature name"
    else
      mkOption {
        type = nixdVisible (
          types.coercedTo types.bool (
            b: { enable = b; } // optionalAttrs (!b) (mapAttrs (_: _: lib.mkDefault false) s.children)
          ) submod
        );
        default = { };
        description = "Enable (`true`), configure, or select sub-features of feature `${dname}`.";
      };

  selectionSubmodule = types.submodule {
    options = mapAttrs (n: u: mkSelectionOption [ n ] u) cfg.features;
  };

  # push priorities down to leaves so `herdr-core = true` (users) and `herdr-core.machines` (hosts) merge
  layerValue =
    ctx: prio: path: u: v:
    let
      s = unitShape u;
      dname = concatStringsSep "." path;
    in
    if isAttrs v && v ? _type then
      v
    else if s.kind != "attrs" then
      mkOverride prio v
    else if builtins.isBool v then
      { enable = mkOverride prio v; }
    else if isAttrs v then
      mapAttrs (
        k: x:
        if k == "enable" || s.fnArgs ? ${k} then
          mkOverride prio x
        else if s.children ? ${k} then
          layerValue ctx prio (path ++ [ k ]) s.children.${k} x
        else
          throw "${ctx}: feature `${dname}` has no `configure` argument or sub-feature '${k}'"
      ) v
    else
      throw "${ctx}: feature `${dname}` expects a bool or an attrset, got ${builtins.typeOf v}";

  layerSelection =
    ctx: prio: sel:
    let
      unknown = filter (k: !(cfg.features ? ${k})) (attrNames sel);
    in
    if unknown != [ ] then
      throw "${ctx}: unknown feature(s) ${concatMapStringsSep ", " (k: "'${k}'") unknown}"
    else
      mapAttrs (k: v: layerValue ctx prio [ k ] cfg.features.${k} v) sel;

  configuredUnit =
    u: arg:
    let
      configured = u.configure arg;
    in
    {
      inherit (u) __kind;
      __name = "${u.__name}:configure";
      __base = u.__name;
      __arg = arg;
      includes = configured.includes or { };
      nixos = configured.nixos or { };
      darwin = configured.darwin or { };
      wsl = configured.wsl or { };
      systemManager = configured.systemManager or { };
      homeManager = configured.homeManager or { };
      hjem = configured.hjem or { };
      exports = mapAttrs (_: v: if isFunction v then [ v ] else v) (configured.exports or { });
      ports = configured.ports or [ ];
      meta = configured.meta or { };
      optionPaths = { };
    };

  # units selected by value `v` (evaluated selection or raw `includes` entry) for unit `u`
  unitsFromValue =
    skip: path: u: v:
    let
      s = unitShape u;
      dname = concatStringsSep "." path;
    in
    if s.kind == "bool" then
      if v == true then
        [ u ]
      else if v == false then
        [ ]
      else
        throw "nixfiles: feature `${dname}` takes a bool, got ${builtins.typeOf v}"
    else if s.kind == "scalar" then
      if v == false then
        [ ]
      else if v == true then
        [ u ]
      else
        [
          u
          (configuredUnit u v)
        ]
    else
      let
        n =
          if builtins.isBool v then
            { enable = v; }
          else if isAttrs v then
            v
          else
            throw "nixfiles: feature `${dname}` expects a bool or an attrset, got ${builtins.typeOf v}";
        unknown = filter (
          k:
          !(
            elem k [
              "enable"
              "__prio"
              "_module"
            ]
            || s.fnArgs ? ${k}
            || s.children ? ${k}
          )
        ) (attrNames n);
        setArgs = filterAttrs (k: x: s.fnArgs ? ${k} && !(isUnset x)) n;
        enabled = n.enable or (setArgs != { });
        missing = filter (k: !s.fnArgs.${k} && !(setArgs ? ${k})) (attrNames s.fnArgs);
        arg =
          if !s.hasConfigure then
            null
          else if s.fnArgs == { } then
            throw "nixfiles: feature `${dname}` has sub-features, so its `configure` must take an attrset of formals"
          else if setArgs != { } then
            if missing != [ ] then
              throw "nixfiles.features.${dname}: missing required argument(s): ${concatStringsSep ", " missing}"
            else
              setArgs
          else if all (x: x) (attrValues s.fnArgs) then
            { }
          else
            null;
        selfUnits = optionals enabled ([ u ] ++ optional (arg != null) (configuredUnit u arg));
        childUnits = concatMap (
          c:
          let
            cPath = path ++ [ c ];
          in
          if skip cPath then [ ] else unitsFromValue skip cPath s.children.${c} (n.${c} or false)
        ) (attrNames s.children);
      in
      if unknown != [ ] then
        throw "nixfiles: feature `${dname}` has no `configure` argument or sub-feature ${
          concatMapStringsSep ", " (k: "'${k}'") unknown
        }"
      else
        selfUnits ++ childUnits;

  noSkip = _: false;

  selectionUnits =
    sel: concatMap (n: unitsFromValue noSkip [ n ] cfg.features.${n} sel.${n}) (attrNames cfg.features);

  valueOn =
    v:
    if builtins.isBool v then
      v
    else if isAttrs v then
      v.enable or false
    else
      true;

  # a sub-feature set to false at least as strongly as its parent's `enable` stays out of `includes`
  explicitlyOff =
    sel: path:
    let
      parent = lib.attrByPath (lib.init path) null sel;
      c = lib.last path;
    in
    length path > 1
    && isAttrs parent
    && parent ? __prio
    && parent ? ${c}
    && (
      let
        p = parent.__prio.${c};
      in
      p < 1500 && p <= parent.__prio.enable && !(valueOn parent.${c})
    );

  skipFor = sels: path: any (sel: explicitlyOff sel path) sels;

  includeUnits =
    skip: owner: incl:
    if !isAttrs incl then
      throw "nixfiles: `includes` of ${owner} must be an attrset like `{ fencr = true; }`"
    else
      concatMap (
        k:
        if cfg.features ? ${k} then
          unitsFromValue skip [ k ] cfg.features.${k} incl.${k}
        else
          throw "nixfiles: ${owner} includes unknown feature '${k}'"
      ) (attrNames incl);

  # topological DAG walk with diamond deduplication and explicit cycle detection
  collectFeatures =
    skip: roots:
    let
      walkDeps =
        visiting: acc: u:
        foldl' (step (visiting ++ [ (unitId u) ])) acc (
          includeUnits skip (describeUnit u) (u.includes or { })
        );
      step =
        visiting: acc: u:
        let
          uid = unitId u;
          argKey = u.__arg or true;
          seenArg = acc.seen.${uid};
        in
        if elem uid visiting then
          throw "nixfiles: circular include '${concatStringsSep " -> " (visiting ++ [ uid ])}'"
        else if !(acc.seen ? ${uid}) then
          let
            afterDeps = walkDeps visiting acc u;
          in
          {
            seen = afterDeps.seen // {
              ${uid} = argKey;
            };
            list = afterDeps.list ++ [ u ];
          }
        # a bare `= true` calls `configure { }`; explicit arguments from another selection replace it
        else if seenArg == argKey || argKey == { } then
          acc
        else if seenArg == { } then
          let
            afterDeps = walkDeps visiting acc u;
          in
          {
            seen = afterDeps.seen // {
              ${uid} = argKey;
            };
            list = map (x: if unitId x == uid then u else x) afterDeps.list;
          }
        else
          throw "nixfiles: ${describeUnit u} is configured with different arguments by more than one selection";
    in
    (foldl' (step [ ]) {
      seen = { };
      list = [ ];
    } roots).list;

  # `laptop` -> [ "workstation" "laptop" ]
  profileChain =
    start:
    let
      go =
        visiting: pName:
        let
          p = cfg.profiles.${pName} or (throw "nixfiles: unknown profile '${pName}'");
        in
        if elem pName visiting then
          throw "nixfiles: circular profile inheritance '${concatStringsSep " -> " (visiting ++ [ pName ])}'"
        else
          (if p.profile == null then [ ] else go (visiting ++ [ pName ]) p.profile) ++ [ pName ];
    in
    if start == null then [ ] else go [ ] start;

  profileChainForHost =
    host:
    let
      chain = profileChain host.profile;
    in
    if host.base then
      optional (cfg.profiles ? base && !(elem "base" chain)) "base" ++ chain
    else
      filter (p: p != "base") chain;

  userVariant =
    ctx: uName: profile:
    if profile == null then
      null
    else
      let
        shared =
          cfg.users.${uName}
            or (throw "${ctx}: `profile = \"${profile}\"` requires `nixfiles.users.${uName}`");
        variants = childUnitsOf shared;
      in
      variants.${profile}
        or (throw "${ctx}: unknown user profile '${profile}'; `nixfiles.users.${uName}` defines: ${concatStringsSep ", " (attrNames variants)}");

  userFeatureLayers =
    ctx: uName: profile:
    let
      shared = cfg.users.${uName} or null;
      variant = userVariant ctx uName profile;
    in
    optional (shared != null) (layerSelection "nixfiles.users.${uName}.features" 900 shared.features)
    ++ optional (variant != null) (
      layerSelection "nixfiles.users.${uName}.${profile}.features" 850 variant.features
    );

  userRoots =
    uName: profile: sel:
    let
      shared = cfg.users.${uName} or null;
    in
    optionals (shared != null) ([ shared ] ++ optional (profile != null) shared.${profile})
    ++ selectionUnits sel;

  hostRoots =
    host: map (p: cfg.profiles.${p}) (profileChainForHost host) ++ selectionUnits host.features;

  activeFeaturesForHost =
    host:
    collectFeatures (skipFor ([ host.features ] ++ map (uCfg: uCfg.features) (attrValues host.users))) (
      hostRoots host
      ++ concatMap (uName: userRoots uName host.users.${uName}.profile host.users.${uName}.features) (
        attrNames host.users
      )
    );

  activeUnitsForHostUser =
    host: uName: uCfg:
    collectFeatures (skipFor ([ uCfg.features ] ++ optional uCfg.receiveHostFeatures host.features)) (
      optionals uCfg.receiveHostFeatures (hostRoots host) ++ userRoots uName uCfg.profile uCfg.features
    );

  normalizePort = p: if builtins.isInt p then "${toString p}/tcp" else p;

  checkPorts =
    hostName: units:
    let
      unitPorts =
        u:
        let
          norm = map normalizePort (u.ports or [ ]);
        in
        if length norm != length (unique norm) then
          throw "nixfiles (${hostName}): duplicate port in ${u.__kind} '${u.__name}'"
        else
          norm;
      # a `:configure` unit shares its owner with the base unit
      claims = concatMap (
        u:
        map (p: {
          ${p} = [ (unitLabel u) ];
        }) (unitPorts u)
      ) units;
      byPort = lib.zipAttrsWith (_: vs: unique (concatLists vs)) claims;
      collisions = filterAttrs (_: owners: length owners >= 2) byPort;
      first = head (attrNames collisions);
    in
    if collisions != { } then
      throw "nixfiles.hosts.${hostName}: port collision on ${first} between ${
        concatStringsSep " and " collisions.${first}
      }"
    else
      true;

  evalExportEntries =
    hostCtx: entries: concatMap (entry: if isFunction entry then entry hostCtx else [ entry ]) entries;

  hostContextFor = hostName: host: {
    name = hostName;
    inherit (host)
      system
      class
      clan
      roaming
      base
      profile
      lan
      lanInterface
      srv
      wan
      wan6
      ;
  };

  exportsForHost =
    hostName: host:
    let
      ctx = hostContextFor hostName host;
      feats = activeFeaturesForHost host;
      allChannels = unique (concatMap (f: attrNames f.exports) feats ++ attrNames host.exports);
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

  # Embedded Home Manager bootstrap shared across NixOS/WSL/Darwin hosts with `homeManager` users.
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

  mkEmbeddedHjem = isDarwin: {
    key = "nixfiles:embedded-hjem:${if isDarwin then "darwin" else "nixos"}";
    imports = [
      (if isDarwin then inputs.hjem.darwinModules.default else inputs.hjem.nixosModules.default)
    ];
    hjem.specialArgs = commonSpecialArgs;
  };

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
      paths = unique (concatMap (u: u.optionPaths.${class} or [ ]) inactive);
    in
    map (p: {
      key = "nixfiles:sink:${class}:${p}";
      options = lib.setAttrByPath (splitString "." p) (lib.mkSinkUndeclaredOptions { });
    }) paths;

  compileFeatureSlice = class: feat: {
    key = "nixfiles:${feat.__kind}:${feat.__name}:${class}";
    imports = [ feat.${class} ];
  };

  usersWithClass = class: users: filterAttrs (_: uCfg: elem class uCfg.classes) users;

  resolveHostUsersModule =
    hostName: host:
    let
      hostCtx = hostContextFor hostName host;
      perUser =
        class:
        mapAttrs (
          uName: uCfg:
          let
            units = activeUnitsForHostUser host uName uCfg;
          in
          {
            _module.args = {
              host = hostCtx;
              user = {
                name = uName;
                inherit (uCfg) profile classes receiveHostFeatures;
              };
            };
            imports =
              map (compileFeatureSlice class) units ++ [ uCfg.${class} ] ++ inactiveSinksModules class units;
          }
        ) (usersWithClass class host.users);
      hmUsers = perUser "homeManager";
      hjemUsers = perUser "hjem";
    in
    optionalAttrs (hmUsers != { }) { home-manager.users = hmUsers; }
    // optionalAttrs (hjemUsers != { }) { hjem.users = hjemUsers; };

  resolveHostModule =
    hostName: host:
    let
      hostCtx = hostContextFor hostName host;
      osFeatures = activeFeaturesForHost host;
      portCheck = checkPorts hostName osFeatures;
      isDarwin = host.class == "darwin";
      nixosOrWsl = host.class == "nixos" || host.class == "wsl";
      hmUserNames = attrNames (usersWithClass "homeManager" host.users);
      hjemUserNames = attrNames (usersWithClass "hjem" host.users);
      usersModules =
        optional (hmUserNames != [ ]) (mkEmbeddedHomeManager isDarwin)
        ++ optional (hjemUserNames != [ ]) (
          if inputs ? hjem then
            mkEmbeddedHjem isDarwin
          else
            throw "nixfiles.hosts.${hostName}.users.${head hjemUserNames}: \"hjem\" in `classes` requires `inputs.hjem` in flake.nix"
        )
        ++ optional (host.users != { }) (resolveHostUsersModule hostName host);
      osClass = if nixosOrWsl then "nixos" else host.class;
    in
    builtins.seq portCheck (
      if host.class == "openwrt" || host.class == "device" then
        { }
      else
        {
          key = "nixfiles:host:${hostName}:${host.class}";
          _module.args.host = hostCtx;
          imports =
            map (compileFeatureSlice osClass) osFeatures
            ++ optionals (host.class == "wsl") (map (compileFeatureSlice "wsl") osFeatures)
            ++ [ host.${osClass} ]
            ++ optional (host.class == "wsl") host.wsl
            ++ optionals (osClass != "systemManager") usersModules
            ++ inactiveSinksModules osClass osFeatures;
        }
    );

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

  optionPathOption =
    manager: kind:
    mkOption {
      type = types.listOf types.str;
      default = [ ];
      description = "Dot-separated ${manager} option roots owned by this ${kind}; replaced with a no-op sink when inactive.";
    };

  mkUnitOptions =
    kind: name:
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

      homeManager = deferredOption "Home Manager module slice for this ${kind}.";

      hjem = deferredOption "Hjem user module slice for this ${kind}.";

      ports = mkOption {
        type = types.listOf (types.either types.port types.str);
        default = [ ];
        description = "Host ports claimed by this ${kind} (TCP port numbers like `8091` or strings like `\"51821/udp\"`), checked for per-host collisions across active features.";
      };

      includes = mkOption {
        type = types.attrsOf types.raw;
        default = { };
        description = "Dependent features pulled in whenever this ${kind} is active (`{ fencr = true; }` or `{ gaming.steam = true; }`).";
      };

      features = mkOption {
        type = types.attrsOf types.raw;
        default = { };
        description = "Default feature selections contributed by this ${kind} (used on profiles and user units; overridable with `= false` on hosts/users).";
      };

      profile = mkOption {
        type = types.nullOr types.str;
        default = null;
        description = "Parent profile name inherited by this ${kind} (for example `laptop` inheriting `workstation`).";
      };

      exports = exportsOption "Cross-host export producers keyed by channel: pure data for `gatus`, `homepage`, and `grafana`, deferred NixOS modules for `authelia` and `caddy`.";

      meta = mkOption {
        type = types.attrsOf types.raw;
        default = { };
        description = "Shared metadata published by this ${kind} (ports, URLs, models, palettes, souls, skills).";
      };

      optionPaths = mkOption {
        type = types.submodule {
          options = {
            nixos = optionPathOption "NixOS" kind;
            darwin = optionPathOption "nix-darwin" kind;
            systemManager = optionPathOption "system-manager" kind;
            homeManager = optionPathOption "Home Manager" kind;
            hjem = optionPathOption "Hjem" kind;
          };
        };
        default = { };
        description = "External option roots declared by this ${kind} so other features can set them without `options ?` guards.";
      };

      configure = mkOption {
        type = types.nullOr (types.functionTo types.attrs);
        default = null;
        description = "Optional function receiving the selection argument (`tuned = \"ppd\"` or `zfs.arcMaxBytes = ...`), returning an inline slice record (`nixos`, `homeManager`, `hjem`, `exports`, `includes`, `ports`, ...).";
      };
    };

  mkUnitType =
    kind:
    types.submodule (
      { name, ... }:
      {
        freeformType = types.attrsOf (mkUnitType "${kind}:${name}");
        options = mkUnitOptions kind name;
      }
    );

  featureType = mkUnitType "feature";
  profileType = mkUnitType "profile";
  userType = mkUnitType "user";

  featuresOption =
    description:
    mkOption {
      type = selectionSubmodule;
      default = { };
      inherit description;
    };

  userProfileOption = mkOption {
    type = types.nullOr types.str;
    default = null;
    description = "Per-user variant defined on `nixfiles.users.<user>.<profile>` (such as `\"workstation\"` or `\"workspace\"`).";
  };

  hostUserType =
    hostName:
    types.submodule (
      { name, config, ... }:
      {
        options = {
          profile = userProfileOption;

          classes = mkOption {
            type = types.listOf (
              types.enum [
                "homeManager"
                "hjem"
              ]
            );
            default = [ "homeManager" ];
            description = "User environment managers active for this user (`\"homeManager\"`, `\"hjem\"`, or both).";
          };

          receiveHostFeatures = mkOption {
            type = types.bool;
            default = true;
            description = "Whether host-level profiles and features also route their `homeManager` and `hjem` slices to this user.";
          };

          homeManager = deferredOption "Home Manager module for this user on this host.";

          hjem = deferredOption "Hjem user module for this user on this host.";

          features = featuresOption "Features active for this user on this host; their OS slices also apply to the host.";
        };

        config.features = mkMerge (
          userFeatureLayers "nixfiles.hosts.${hostName}.users.${name}" name config.profile
        );
      }
    );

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

        base = mkOption {
          type = types.bool;
          default =
            !(elem config.class [
              "openwrt"
              "device"
            ]);
          description = "Whether to apply `nixfiles.profiles.base` automatically to this OS host.";
        };

        profile = mkOption {
          type = types.nullOr (types.enum (attrNames cfg.profiles));
          default = null;
          description = "Machine profile (`server`, `workstation`, `laptop`) active on this host.";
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

        features = featuresOption "Features active on this host (`btrfs = true;`, `tuned = \"ppd\";`, `zfs.arcMaxBytes = ...;`); profile defaults can be overridden with `= false`.";

        exports = exportsOption "Host-level export producers keyed by channel, merged with those of the host's active features.";

        users = mkOption {
          type = types.attrsOf (hostUserType name);
          default = { };
          description = "Per-host users; the OS slices of their shared unit, profile variant, and features also apply to the host.";
        };

        resolvedModule = mkOption {
          type = types.raw;
          internal = true;
          readOnly = true;
          default = resolveHostModule name config;
        };
      };

      config.features = mkMerge (
        lib.imap0 (
          i: pName:
          layerSelection "nixfiles.profiles.${pName}.features" (950 - i * 10) cfg.profiles.${pName}.features
        ) (profileChainForHost config)
      );
    }
  );

  homeType = types.submodule (
    { name, config, ... }:
    let
      defaultUser = head (splitString "@" name);
      isDarwin = lib.hasSuffix "-darwin" config.system;
    in
    {
      options = {
        system = systemOption;

        user = mkOption {
          type = types.nullOr types.str;
          default = if cfg.users ? ${defaultUser} then defaultUser else null;
          description = "Optional `nixfiles.users.<user>` entry whose shared features and Home Manager config this standalone home inherits.";
        };

        profile = userProfileOption;

        features = featuresOption "Features active for this standalone home.";

        homeManager = deferredOption "Home Manager module for this standalone home.";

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

      config.features = mkMerge (
        if config.user == null then
          (if config.profile != null then throw "nixfiles.homes.${name}: `profile` requires `user`" else [ ])
        else
          userFeatureLayers "nixfiles.homes.${name}" config.user config.profile
      );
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
  allExportChannels = unique (concatMap attrNames (attrValues perHostExports));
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
      specialArgs = commonSpecialArgs // {
        host = hostContextFor name host;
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
      specialArgs = commonSpecialArgs // {
        host = hostContextFor name host;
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
      extraSpecialArgs = commonSpecialArgs // {
        host = hostContextFor name host;
      };
      modules = [
        { nixpkgs.hostPlatform = lib.mkDefault host.system; }
        host.resolvedModule
      ];
    };

  instantiateStandaloneHome =
    _name: home:
    let
      hmFeatures = collectFeatures (skipFor [ home.features ]) (
        if home.user != null then
          userRoots home.user home.profile home.features
        else
          selectionUnits home.features
      );
    in
    inputs.home-manager.lib.homeManagerConfiguration {
      pkgs = pkgsForSystem home.system;
      extraSpecialArgs = commonSpecialArgs // {
        host = null;
        user = {
          name = home.username;
          inherit (home) profile homeDirectory stateVersion;
        };
      };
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
      description = "Cross-class feature definitions (`nixos`, `darwin`, `wsl`, `systemManager`, `homeManager`, `hjem`, `includes`, `exports`, `ports`).";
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

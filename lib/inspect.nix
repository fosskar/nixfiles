{ config, lib, ... }:
let
  inherit (lib)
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
    findFirst
    head
    isAttrs
    listToAttrs
    mapAttrs
    mapAttrsToList
    mkOption
    optional
    optionalString
    replaceStrings
    reverseList
    sort
    splitString
    types
    unique
    ;

  cfg = config.nixfiles;

  inherit (cfg._internal)
    activeFeaturesForHost
    activeUnitsForHostUser
    includeUnits
    noSkip
    perHostExports
    profileChainForHost
    selectionUnits
    subUnitsOf
    unitLabel
    ;

  sortStrings = sort (a: b: a < b);

  # `feature:gaming` -> `feature`
  unitRole = u: head (splitString ":" u.__kind);
  isFeatureUnit = u: unitRole u == "feature" && (u.__hasContent or true);

  # features keep their dotted label; profiles and users get a prefix so they stay distinct
  unitName = u: if unitRole u == "feature" then unitLabel u else "${unitRole u}:${unitLabel u}";

  featureNames = units: sortStrings (unique (map unitLabel (filter isFeatureUnit units)));

  isOsHost =
    host:
    !(elem host.class [
      "openwrt"
      "device"
    ]);
  osHosts = filterAttrs (_: isOsHost) cfg.hosts;

  activeUnits = mapAttrs (_: activeFeaturesForHost) osHosts;
  activeNames = mapAttrs (_: featureNames) activeUnits;

  featureUnits = filter (u: u.__hasContent) (concatMap subUnitsOf (attrValues cfg.features));
  allFeatureNames = map unitLabel featureUnits;

  # raw selections (`features` of profiles and user units, `includes`)

  selectedUnits = owner: sel: includeUnits noSkip owner sel;

  includesOf = u: featureNames (selectedUnits (unitName u) (u.includes or { }));
  featureIncludes = listToAttrs (
    map (u: {
      name = unitLabel u;
      value = includesOf u;
    }) featureUnits
  );

  profileSelections = mapAttrs (
    pName: p: selectedUnits "nixfiles.profiles.${pName}.features" p.features
  ) cfg.profiles;

  userSelections = listToAttrs (
    map (u: {
      name = unitLabel u;
      value = selectedUnits "nixfiles.users.${unitLabel u}.features" u.features;
    }) (concatMap subUnitsOf (attrValues cfg.users))
  );

  profileFeatures = mapAttrs (_: featureNames) profileSelections;
  userFeatures = mapAttrs (_: featureNames) userSelections;

  # `configure` argument the selection passes to `name`, or null
  argOf =
    units: name:
    let
      configured = filter (u: u ? __arg && unitLabel u == name) units;
    in
    if configured == [ ] then null else (head configured).__arg;

  # true (enables), false (explicitly disables), or null (does not mention `name`)
  rawState =
    sel: enabled: name:
    if elem name enabled then
      true
    else
      let
        v = lib.attrByPath (splitString "." name) null sel;
      in
      if v == false || (isAttrs v && (v.enable or null) == false) then false else null;

  profileState = pName: rawState cfg.profiles.${pName}.features profileFeatures.${pName};

  userState =
    uLabel:
    rawState (lib.attrByPath (splitString "." uLabel) { } cfg.users).features userFeatures.${uLabel};

  # the most specific layer mentioning `name` decides; returns it only when it enables `name`
  decidingLayer =
    state: layers: name:
    let
      decider = findFirst (l: state l name != null) null layers;
    in
    if decider != null && state decider name then decider else null;

  # sources: [{ label, node, arg }]; node is `host`, `profile:<p>`, or `user:<u>` for the host graph
  provenance =
    hostName: host: name:
    let
      chain = profileChainForHost host;
      profileOrigin = decidingLayer profileState (reverseList chain) name;
      profileArg = if profileOrigin == null then null else argOf profileSelections.${profileOrigin} name;
      hostUnits = selectionUnits host.features;
      hostArg = argOf hostUnits name;
      hostSources = optional (elem name (featureNames hostUnits)) (
        if profileOrigin == null || hostArg != profileArg then
          {
            label = "host:${hostName}";
            node = "host";
            arg = hostArg;
          }
        else
          {
            label = "profile:${profileOrigin}";
            node = "profile:${profileOrigin}";
            arg = profileArg;
          }
      );

      perUser = mapAttrs (
        uName: uCfg:
        let
          layers =
            optional (uCfg.profile != null) "${uName}.${uCfg.profile}" ++ optional (cfg.users ? ${uName}) uName;
          origin = decidingLayer userState layers name;
          originArg = if origin == null then null else argOf userSelections.${origin} name;
          units = selectionUnits uCfg.features;
          uArg = argOf units name;
        in
        {
          inherit origin;
          sources = optional (elem name (featureNames units)) (
            if origin == null || uArg != originArg then
              {
                label = "host:${hostName}.users.${uName}";
                node = "user:${uName}";
                arg = uArg;
              }
            else
              {
                label = "user:${origin}";
                node = "user:${uName}";
                arg = originArg;
              }
          );
        }
      ) host.users;

      parents = sortStrings (
        unique (
          map unitName (
            filter (u: elem name (includesOf u)) (
              filter (u: !(isFeatureUnit u) || unitLabel u != name) activeUnits.${hostName}
            )
          )
        )
      );
    in
    {
      active = elem name activeNames.${hostName};
      sources = hostSources ++ concatMap (p: p.sources) (attrValues perUser);
      inherit parents;
      # enabling layers still in effect below a host or host-user `= false`
      overridden =
        optional (profileOrigin != null) "profile:${profileOrigin}"
        ++ concatMap (p: optional (p.origin != null) "user:${p.origin}") (attrValues perUser);
    };

  formatArg =
    arg:
    optionalString (arg != null && !(builtins.isBool arg) && arg != { }) " (${builtins.toJSON arg})";

  explain =
    hostName: name: p:
    if !p.active then
      if p.overridden != [ ] then
        "disabled on host:${hostName} (overrides ${concatStringsSep ", " p.overridden})"
      else
        "inactive"
    else if p.sources != [ ] then
      concatMapStringsSep ", " (s: s.label + formatArg s.arg) p.sources
    else if p.parents != [ ] then
      "included by ${concatStringsSep ", " p.parents}"
    else
      throw "nixfiles.inspect.why.${hostName}.${name}: active without a known source";

  provenanceByHost = mapAttrs (
    hostName: host: lib.genAttrs allFeatureNames (provenance hostName host)
  ) osHosts;

  # hosts and features

  hosts = mapAttrs (
    name: host:
    let
      os = isOsHost host;
    in
    {
      inherit name;
      inherit (host)
        class
        system
        clan
        roaming
        lan
        lanInterface
        srv
        wan
        wan6
        base
        profile
        ;
      profileChain = if os then profileChainForHost host else [ ];
      features = activeNames.${name} or [ ];
      users =
        if os then
          mapAttrs (uName: uCfg: {
            inherit (uCfg) profile classes receiveHostFeatures;
            features = featureNames (activeUnitsForHostUser host uName uCfg);
          }) host.users
        else
          { };
      exportChannels = sortStrings (attrNames perHostExports.${name});
    }
  ) cfg.hosts;

  features = listToAttrs (
    map (
      u:
      let
        name = unitLabel u;
      in
      {
        inherit name;
        value = {
          inherit name;
          hasConfigure = u.configure != null;
          includes = featureIncludes.${name};
          includedBy = sortStrings (filter (n: elem name featureIncludes.${n}) (attrNames featureIncludes));
          profiles = filter (p: elem name profileFeatures.${p}) (attrNames profileFeatures);
          users = filter (uLabel: elem name userFeatures.${uLabel}) (attrNames userFeatures);
          hosts = filter (h: elem name activeNames.${h}) (attrNames activeNames);
        };
      }
    ) featureUnits
  );

  # mermaid

  nodeId =
    prefix: s: "${prefix}_${replaceStrings [ "-" "." ":" "@" " " ] [ "_" "__" "___" "_at_" "_" ] s}";
  node = id: label: "${id}[\"${replaceStrings [ "\"" ] [ "#quot;" ] label}\"]";
  flowchart = lines: concatStringsSep "\n" ([ "flowchart LR" ] ++ map (l: "  " + l) lines) + "\n";

  hostId = nodeId "h";

  hostAddress =
    host:
    findFirst (a: a != null) null [
      host.lan
      host.srv
      host.wan
    ];

  hostNodeLabel =
    name: host:
    let
      chain = profileChainForHost host;
      shownChain = if filter (p: p != "base") chain != [ ] then filter (p: p != "base") chain else chain;
      details =
        optional (hostAddress host != null) (hostAddress host)
        ++ optional (isOsHost host && shownChain != [ ]) (concatStringsSep " > " shownChain);
    in
    if details == [ ] then name else "${name} (${concatStringsSep " · " details})";

  subgraph =
    id: title: lines:
    optional (lines != [ ]) "subgraph ${id}[\"${title}\"]"
    ++ map (l: "  " + l) lines
    ++ optional (lines != [ ]) "end";

  hostsOfClass = classes: filterAttrs (_: h: elem h.class classes) cfg.hosts;

  hostNodes = hs: mapAttrsToList (name: host: node (hostId name) (hostNodeLabel name host)) hs;

  # channels whose collectors run wherever the same-named feature is active
  collectorChannels = [
    "caddy"
    "gatus"
    "grafana"
    "homepage"
    "pocket-id"
  ];
  exportHubs = filter (h: any (c: elem c activeNames.${h}) collectorChannels) (attrNames osHosts);

  exportedChannels = name: filter (c: (perHostExports.${name}.${c} or [ ]) != [ ]) collectorChannels;

  fleet = flowchart (
    subgraph "os_hosts" "OS hosts" (
      hostNodes (hostsOfClass [
        "nixos"
        "darwin"
        "wsl"
        "systemManager"
      ])
    )
    ++ subgraph "openwrt_hosts" "OpenWrt" (hostNodes (hostsOfClass [ "openwrt" ]))
    ++ subgraph "device_hosts" "devices" (hostNodes (hostsOfClass [ "device" ]))
    ++ concatLists (
      mapAttrsToList (
        hName: host:
        mapAttrsToList (
          uName: uCfg:
          let
            uId = nodeId "u" "${uName}@${hName}";
          in
          "${hostId hName} --- ${
            node uId ("${uName}@${hName}" + optionalString (uCfg.profile != null) " (${uCfg.profile})")
          }"
        ) host.users
      ) osHosts
    )
    ++ concatMap (
      hub:
      concatMap (
        src:
        let
          channels = exportedChannels src;
        in
        optional (
          src != hub && channels != [ ]
        ) "${hostId src} -. \"exports: ${concatStringsSep ", " channels}\" .-> ${hostId hub}"
      ) (attrNames cfg.hosts)
    ) exportHubs
  );

  hostGraph =
    hostName: host:
    let
      hId = hostId hostName;
      chain = profileChainForHost host;
      prov = provenanceByHost.${hostName};
      active = activeNames.${hostName};
      sourceNode =
        n:
        if n == "host" then
          hId
        else if lib.hasPrefix "profile:" n then
          nodeId "p" (lib.removePrefix "profile:" n)
        else
          nodeId "u" (head (splitString "." (lib.removePrefix "user:" n)));
      featureId = nodeId "f";
      chainEdges = lib.zipListsWith (a: b: "${a} --> ${b}") ([ hId ] ++ map (nodeId "p") chain) (
        map (nodeId "p") chain
      );
      userNodes = mapAttrsToList (
        uName: uCfg:
        "${hId} --> ${
          node (nodeId "u" uName) (
            "user:${uName}" + optionalString (uCfg.profile != null) " (${uCfg.profile})"
          )
        }"
      ) host.users;
      sourceEdges = concatMap (
        name: map (s: "${sourceNode s.node} --> ${featureId name}") prov.${name}.sources
      ) active;
      # profile and user units sit on the source nodes; `:configure` units share their feature node
      unitNode =
        u:
        if isFeatureUnit u then
          featureId (unitLabel u)
        else if unitRole u == "profile" then
          nodeId "p" (unitLabel u)
        else
          nodeId "u" (head (splitString "." (unitLabel u)));
      includeEdges = concatMap (
        u: map (n: "${unitNode u} --> ${featureId n}") (filter (n: elem n active) (includesOf u))
      ) activeUnits.${hostName};
    in
    flowchart (
      [ (node hId (hostNodeLabel hostName host)) ]
      ++ map (p: node (nodeId "p" p) "profile:${p}") chain
      ++ map (n: node (featureId n) n) active
      ++ chainEdges
      ++ userNodes
      ++ unique (sourceEdges ++ includeEdges)
    );
in
{
  options.nixfiles.inspect = mkOption {
    type = types.raw;
    readOnly = true;
    default = {
      inherit hosts features;
      why = mapAttrs (hostName: mapAttrs (explain hostName)) provenanceByHost;
      mermaid = {
        inherit fleet;
        hosts = mapAttrs hostGraph osHosts;
      };
    };
    description = "Read-only views of resolved hosts, features, provenance, and Mermaid graphs.";
  };
}

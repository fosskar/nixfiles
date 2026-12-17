{ config, lib, ... }:
let
  inherit (config.flake) hosts router;
  subnet = ip: lib.concatStringsSep "." (lib.init (lib.splitString "." ip));
  # machines that never leave the home lan; laptop roams
  stationary = [
    "nixbox"
    "nixworker"
    "desktop"
    "ha-green"
  ];
in
{
  # Machine IPs live on `nixfiles.hosts.<machine>.{lan,wan,wan6}` in `machines/<machine>/host.nix`
  # and are synced into `flake.hosts` by `modules/flake-parts/features.nix`.
  # Outside flake.hosts because clan inventory treats flake.hosts as machines.
  flake.router = {
    lan = "192.168.10.1";
    srv = "192.168.20.1";
  };

  flake.ap = {
    lan = "192.168.10.2";
  };

  flake.devices = {
    jetkvmNixworker = "192.168.20.211";
    nixboxBmc = "192.168.20.205";
    printer = "192.168.10.153";
  };

  # Direct LAN IP when both hosts are stationary and target is in srv (router blocks srv -> lan).
  flake.lanAddress =
    from: to:
    if
      lib.elem from stationary && lib.elem to stationary && subnet hosts.${to}.lan == subnet router.srv
    then
      hosts.${to}.lan
    else
      null;

  flake.netbirdHost =
    clanLib: exports: machine:
    let
      nbExports = lib.attrValues (
        clanLib.selectExports (
          scope: scope.serviceName == "netbird" && scope.machineName == machine
        ) exports
      );
      nbHosts = lib.concatMap (
        e: map (h: h.plain) (lib.filter (h: h ? plain) (e.peer.hosts or [ ]))
      ) nbExports;
    in
    if nbHosts != [ ] then lib.head nbHosts else null;
}

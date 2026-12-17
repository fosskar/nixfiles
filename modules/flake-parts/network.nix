{ config, lib, ... }:
let
  inherit (config.flake) hosts router;
  subnet = ip: lib.concatStringsSep "." (lib.init (lib.splitString "." ip));
  isStationaryLan =
    name:
    let
      host = config.nixfiles.hosts.${name} or null;
    in
    host != null && host.lan != null && !host.roaming;
in
{
  flake.domains = {
    local = "nx3.eu";
    public = "fosskar.eu";
    acmeEmail = "letsencrypt.unpleased904@passmail.net";
  };

  # Outside `flake.hosts` because clan inventory treats `flake.hosts` keys as NixOS machines.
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

  # Direct LAN IP when both hosts are stationary on the home LAN and target is in srv (router blocks srv -> lan).
  flake.lanAddress =
    from: to:
    if isStationaryLan from && isStationaryLan to && subnet hosts.${to}.lan == subnet router.srv then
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

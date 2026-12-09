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
  flake.hosts = {
    gateway.wan = "138.201.155.21";
    gateway.wan6 = "2a01:4f8:c17:b207::1";
    nixbox.lan = "192.168.20.200";
    nixworker.lan = "192.168.20.210";
    desktop.lan = "192.168.10.100";
    laptop.lan = "192.168.10.150";
    ha-green.lan = "192.168.10.50";
  };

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

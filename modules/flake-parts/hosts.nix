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
  # machine ip facts, single source of truth. pure metadata; reachable
  # everywhere via self/flake-self (modules) and config.flake.hosts
  # (flake-parts/clan). consumers: clan inventory (internet),
  # machines/*/networking.nix, feature-module trusted proxies.
  flake.hosts = {
    gateway.wan = "138.201.155.21";
    gateway.wan6 = "2a01:4f8:c17:b207::1";
    nixbox.lan = "192.168.20.200";
    nixworker.lan = "192.168.20.210";
    desktop.lan = "192.168.10.100";
    laptop.lan = "192.168.10.150";
    ha-green.lan = "192.168.10.50";
  };

  # the openwrt router's address on each network; gateway and dns (adguard)
  # for the machines there. outside flake.hosts, which the clan inventory
  # treats as a list of machines
  flake.router = {
    lan = "192.168.10.1";
    srv = "192.168.20.1";
  };

  # the openwrt access point on lan; outside flake.hosts for the same reason
  flake.ap = {
    lan = "192.168.10.2";
  };

  # non-nixos network devices (bmcs, kvms, printers)
  flake.devices = {
    jetkvmNixworker = "192.168.20.211";
    nixboxBmc = "192.168.20.205";
    printer = "192.168.10.153";
  };

  # lan ip that `from` dials to reach `to` without an overlay, or null when
  # `from` must use an overlay. both must be stationary and `to` must sit in
  # srv: the router forwards lan -> srv but rejects srv -> lan
  flake.lanAddress =
    from: to:
    if
      lib.elem from stationary && lib.elem to stationary && subnet hosts.${to}.lan == subnet router.srv
    then
      hosts.${to}.lan
    else
      null;

  # netbird dns name exported by the netbird clan-service for `machine`, or
  # null when the machine has no plain netbird host export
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

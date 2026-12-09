{
  flake.modules.nixos.netbirdServerStack.disabledModules = [
    "services/networking/netbird/server.nix"
    "services/networking/netbird/management.nix"
    "services/networking/netbird/signal.nix"
  ];
}

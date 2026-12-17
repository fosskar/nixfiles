{
  home-manager.users.simon = {
    imports = [
      ./kanshi.nix
      ./noctalia.nix
    ];
    programs.herdr-core.machines = [ "workspace" ];
  };
}

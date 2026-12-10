{
  self,
  ...
}:
{
  home-manager.users.simon = {
    imports = [
      self.modules.homeManager.herdrApp
      self.modules.homeManager.herdrCore
      self.modules.homeManager.noctalia
      ./kanshi.nix
      ./niri.nix
      ./noctalia.nix
    ];
    programs.herdr-core.machines = [ "workspace" ];
  };
}

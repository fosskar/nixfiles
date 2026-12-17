{
  self,
  ...
}:
{
  home-manager.users.simon = {
    imports = [
      self.modules.homeManager.herdrApp
      self.modules.homeManager.herdrCore
      ./kanshi.nix
      ./noctalia.nix
    ];
    programs.herdr-core.machines = [ "workspace" ];
  };
}

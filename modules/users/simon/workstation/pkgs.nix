{
  nixfiles.users.simon.workstation.homeManager =
    { pkgs, ... }:
    {
      home.packages = [
        # small channel: signal hard-expires old clients; stay ahead of the cutoff
        pkgs.small.signal-desktop

        pkgs.spotify
        pkgs.imv
        pkgs.obsidian

        pkgs.ausweisapp

        pkgs.pdfcraft
        pkgs.photocraft
        pkgs.vectorcraft
      ];
    };
}

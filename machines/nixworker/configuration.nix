{
  self,
  inputs,
  nflib,
  ...
}:
{
  imports = [
    self.modules.nixos.btrfs
    self.modules.nixos.systemdBoot
    self.modules.nixos.intelGpu
    self.modules.nixos.immichMl
    self.modules.nixos.llamaCppRpcServer
    self.modules.nixos.siloTranscodeNode
    self.modules.nixos.tunedServerPowersave
    self.modules.nixos.nixbot
    self.modules.nixos.cveScan
    self.modules.nixos.radicleMirror
    self.modules.nixos.tangledKnot
    self.modules.nixos.tangledMirror
    self.modules.nixos.homeManager
    self.modules.nixos.nixAccessTokens
    self.modules.nixos.sandServer
  ]
  ++ (nflib.scanPaths ./. { });

  srvos.boot.consoles = [ "tty0" ];

  nix.settings = {
    nix-path = [ "nixpkgs=${inputs.nixpkgs}" ];
    # shared builder for nixbox (cuda) and desktop (gaming)
    substituters = [
      "https://nix-gaming.cachix.org"
      "https://cache.nixos-cuda.org"
    ];
    trusted-public-keys = [
      "nix-gaming.cachix.org-1:nbjlureqMbRAxR1gJ/f3hxemL9svXaZF/Ees8vCUUs4="
      "cache.nixos-cuda.org:74DUi4Ye579gUqzH4ziL9IyiJBlDpMRn9MBN8oNan9M="
    ];
    min-free = 500 * 1024 * 1024 * 1024;
    max-free = 550 * 1024 * 1024 * 1024;
  };

  # reap dead SSH clients in 90s so stale RemoteForward sockets don't hang relays
  services.openssh.settings = {
    ClientAliveInterval = 30;
    ClientAliveCountMax = 3;
  };

  programs.nix-ld.enable = true;

  boot.binfmt.emulatedSystems = [ "aarch64-linux" ];

  # prioritize interactive SSH sessions over nixbot/remote builds under contention
  systemd.slices.user.sliceConfig = {
    CPUWeight = 1000;
    IOWeight = 1000;
  };
}

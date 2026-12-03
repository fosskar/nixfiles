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

  # reap half-dead client connections (suspended laptop) within 90s so their
  # RemoteForward sockets stop accepting; otherwise kernel TCP keepalive holds
  # them for ~2h and the socket relays (users/workspace) hang on them
  services.openssh.settings = {
    ClientAliveInterval = 30;
    ClientAliveCountMax = 3;
  };

  programs.nix-ld.enable = true;

  boot.binfmt.emulatedSystems = [ "aarch64-linux" ];

  # ssh sessions (sshd-session lands in user.slice too) win against nixbot
  # and remote builds under contention; idle sessions cost builds nothing
  systemd.slices.user.sliceConfig = {
    CPUWeight = 1000;
    IOWeight = 1000;
  };
}

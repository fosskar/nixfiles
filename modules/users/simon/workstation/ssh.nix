{
  nixfiles.users.simon.profiles.workstation.homeManager = _: {
    programs.ssh = {
      # Public DNS hits gateway; reach nixworker's knot sshd directly over NetBird.
      settings."knot.fosskar.eu" = {
        HostName = "nixworker.s";
        User = "git";
      };
      settings."*" = {
        User = "root";
        # Keep gpg-agent working when SSH_AUTH_SOCK is stripped (e.g. nixos-rebuild-ng).
        IdentityAgent = "/run/user/1000/gnupg/S.gpg-agent.ssh";
      };
    };
  };
}

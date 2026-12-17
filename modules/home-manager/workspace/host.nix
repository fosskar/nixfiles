_: {
  nixfiles.features.workspaceHost.nixos = {
    # Let reconnecting clients replace stale %t/fwd sockets.
    services.openssh.settings.StreamLocalBindUnlink = true;
    # sshd gates unix RemoteForwards on AllowTcpForwarding, so "local" would deny them.
    services.openssh.extraConfig = ''
      Match User simon
        AllowAgentForwarding yes
        AllowTcpForwarding yes
        # remote tcp listens stay off; PermitListen does not apply to socket paths
        PermitListen none
    '';

    # Shared with modules/nixos/hardware/yubikey/gpg-ssh.nix.
    clan.core.vars.generators.yubikey = {
      share = true;
      files = {
        "gpg-pubkey.asc".secret = false;
        "id_yubikey.pub".secret = false;
      };
      script = "true";
    };

    programs.gnupg.agent.enable = false;
  };

  nixfiles.features.workspaceHost.homeManager = {
    home.sessionVariables.BROWSER = "remote-portal";

    # Export in shellInit: non-login herdr panes skip hm-session-vars.
    programs.fish.shellInit = ''
      set -gx SSH_AUTH_SOCK /run/user/1000/ssh-agent.sock
      set -gx BROWSER remote-portal
    '';
  };
}

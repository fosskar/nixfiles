{
  nixfiles.users.simon.workspace.homeManager = {
    # Upstream radicle-node unit has no [Install] without lazy sockets.
    systemd.user.services.radicle-node.Install.WantedBy = [ "default.target" ];
  };
}

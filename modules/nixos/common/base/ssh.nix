{
  flake.modules.nixos.base = _: {
    # github.com, gitlab.com, and git.sr.ht come from srvos.common
    programs.ssh.knownHosts."tangled.sh".publicKey =
      "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAII2UShEm/FFPmYZUizaPnIqOJuynoCQpcLhl5PPHd02n";
  };
}

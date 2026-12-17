# preservation over impermanence

this repo switched from [impermanence](https://github.com/nix-community/impermanence) to [preservation](https://github.com/nix-community/preservation) for opt-in state persistence.

## why switch

### alignment with nixos direction

nixos is moving toward **interpreter-less boot** - removing bash and other interpreters from the critical boot path for security. this is part of [nixos security phase 2](https://github.com/nix-community/projects/blob/main/proposals/nixpkgs-security-phase2.md).

**impermanence** uses:

- bash scripts in nixos activation scripts
- custom systemd services with bash to manage mounts/permissions
- works with both scripted and systemd initrd

**preservation** uses:

- static systemd mount units generated at build time
- systemd-tmpfiles rules (no runtime scripts)
- requires `boot.initrd.systemd.enable` (no scripted initrd)

preservation generates pure systemd configuration - no interpreters needed at runtime.

### technical differences

| criterion      | impermanence                    | preservation                          |
| -------------- | ------------------------------- | ------------------------------------- |
| implementation | bash activation scripts         | static systemd mount units + tmpfiles |
| initrd         | scripted or systemd             | systemd only                          |
| config style   | magic runtime logic             | explicit (when, how, permissions)     |
| scope          | nixos + standalone home-manager | nixos only                            |
| mount options  | `hideMounts` (x-gvfs-hide)      | configurable `commonMountOptions`     |

### why this matters

1. **security**: fewer interpreters in boot = smaller attack surface
2. **predictability**: static config vs runtime decisions
3. **future-proof**: systemd initrd is where nixos is headed
4. **debuggability**: can inspect generated mount units directly

## config

add `nixfiles.features.preservation` to `features` in `machines/<machine>/host.nix`, then use the upstream preservation option tree:

```nix
{
  preservation = {
    rollback = {
      type = "btrfs"; # or "zfs", "bcachefs", "none"
      deviceLabel = "nixos";
    };

    preserveAt."/persist" = {
      directories = [
        {
          directory = "/var/lib/myapp";
          how = "bindmount";
          user = "myapp";
          group = "myapp";
        }
      ];

      files = [
        {
          file = "/etc/myconfig";
          how = "symlink";
          createLinkTarget = true;
        }
      ];
    };
  };
}
```

repo-local rollback options live under `preservation.rollback.*`. persisted files and directories live under upstream `preservation.preserveAt."/persist"`.

note: preservation requires `boot.initrd.systemd.enable = true`.

## references

- [preservation docs](https://nix-community.github.io/preservation/)
- [preservation vs impermanence comparison](https://nix-community.github.io/preservation/impermanence-comparison.html)
- [nixos security phase 2](https://github.com/nix-community/projects/blob/main/proposals/nixpkgs-security-phase2.md)

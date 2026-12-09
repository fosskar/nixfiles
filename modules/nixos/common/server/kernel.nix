{
  flake.modules.nixos.server = {
    security.forcePageTableIsolation = true;

    boot = {
      kernelModules = [ "nf_conntrack" ];

      kernelParams = [
        "panic=1"
        "boot.panic_on_fail"
        # panic on oops to stop exploits mid-flight (workstations keep default)
        "oops=panic"
        "debugfs=off"
        "integrity_audit=1"
      ];

      blacklistedKernelModules = [
        "snd_hda_intel"
        "snd_hda_codec"
        "snd_hwdep"
        "snd_pcm"
        "snd_timer"
        "snd"
        "soundcore"

        "ath3k"
        "bluetooth"
        "btusb"

        "cfg80211"
        "rfkill"

        "adfs"
        "affs"
        "bfs"
        "befs"
        "cramfs"
        "efs"
        "freevxfs"
        "f2fs"
        "hfs"
        "hpfs"
        "jfs"
        "minix"
        "nilfs2"
        "omfs"
        "qnx4"
        "qnx6"
        "sysv"
        "ufs"
      ];
    };
  };
}

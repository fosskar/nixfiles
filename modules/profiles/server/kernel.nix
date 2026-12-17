{
  nixfiles.profiles.server.nixos = {
    boot = {
      kernelParams = [
        "panic=1"
        # panic on oops to stop exploits mid-flight (workstations keep default)
        "oops=panic"
        "debugfs=off"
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

        "f2fs"
      ];
    };
  };
}

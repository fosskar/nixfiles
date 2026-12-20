{
  nixfiles.features.power.deep-sleep.nixos = {
    systemd.sleep.settings.Sleep = {
      SuspendState = "mem";
      MemorySleepMode = "deep";
    };
  };
}

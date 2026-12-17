{
  nixfiles.features.deepSleep.nixos = {
    systemd.sleep.settings.Sleep = {
      SuspendState = "mem";
      MemorySleepMode = "deep";
    };
  };
}

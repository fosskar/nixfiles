{ nixfiles, ... }:
{
  nixfiles.features.tuned-ppd = {
    includes = [ nixfiles.features.tuned ];
    nixos = {
      services.tuned = {
        ppdSupport = true;
        settings.dynamic_tuning = true;
        ppdSettings = {
          battery.balanced = "laptop-battery-powersave";
          profiles = {
            power-saver = "powersave";
            balanced = "balanced";
            performance = "latency-performance";
          };
        };
      };
    };
  };
}

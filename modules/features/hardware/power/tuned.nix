{ lib, ... }:
{
  nixfiles.features.power.tuned.nixos =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    {
      services.tuned = {
        enable = true;
        ppdSupport = lib.mkDefault false;

        # tuned without the tuna gui and its gtk closure
        package = pkgs.tuned.overrideAttrs (old: {
          propagatedBuildInputs = builtins.filter (
            drv: (drv.pname or drv.name or "") != "tuna"
          ) old.propagatedBuildInputs;

          dontWrapGApps = true;
          makeWrapperArgs = builtins.filter (arg: arg != "\${gappsWrapperArgs[@]}") old.makeWrapperArgs;

          postInstall = (old.postInstall or "") + ''
            rm -f $out/share/applications/tuned-gui.desktop
            rm -rf $out/share/icons
          '';

          # move-sbin relocates tuned-gui after postInstall, so drop it in postFixup
          postFixup = (old.postFixup or "") + ''
            rm -f $out/bin/tuned-gui $out/bin/.tuned-gui-wrapped
          '';
        });
      };

      # unit ships with the tuned package even when ppdSupport=false
      systemd.services.tuned-ppd.enable = lib.mkIf (!config.services.tuned.ppdSupport) false;

      # nixos-hardware may enable tlp; tuned conflicts with it
      services.tlp.enable = lib.mkForce false;
    };

  nixfiles.features.power.tuned.configure =
    profile:
    if profile == "ppd" then
      {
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
          # default HybridSleep fails with protectKernelImage (nohibernate)
          services.upower.criticalPowerAction = lib.mkDefault "PowerOff";
        };
      }
    else
      {
        nixos = {
          services.tuned.recommend.${profile} = { };
          systemd.services.tuned.restartTriggers = [ profile ];
        };
      };
}

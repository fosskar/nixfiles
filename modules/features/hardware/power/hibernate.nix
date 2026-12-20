{
  nixfiles.features.power.hibernate.configure =
    {
      # physical block offset of the swapfile (`sudo filefrag -v /swapfile | awk '$1 == "0:" {print $4}' | tr -d .`)
      resumeOffset,
      path ? "/swapfile",
      size ? 64 * 1024,
      resumeDevice ? "/dev/disk/by-label/nixos",
      hibernateDelay ? "30min",
    }:
    {
      nixos =
        { lib, ... }:
        {
          security.protectKernelImage = lib.mkForce false;

          swapDevices = [
            {
              device = path;
              inherit size;
            }
          ];

          boot.resumeDevice = resumeDevice;
          boot.kernelParams = [ "resume_offset=${toString resumeOffset}" ];

          services.logind.settings.Login = {
            HandleHibernateKey = lib.mkForce "hibernate";
            HandleLidSwitch = lib.mkForce "suspend-then-hibernate";
            HandleLidSwitchExternalPower = lib.mkForce "suspend-then-hibernate";
          };

          systemd.sleep.settings.Sleep.HibernateDelaySec = hibernateDelay;
        };
    };
}

{
  nixfiles.profiles.workstation.nixos =
    { pkgs, ... }:
    {
      services.printing = {
        enable = true;
        # cupsd rejects empty Printcap; write to /run instead of /etc
        extraFilesConf = "Printcap /run/cups/printcap";
      };
      environment.systemPackages = [ pkgs.system-config-printer ];
    };
}

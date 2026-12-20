{ inputs, ... }:
{
  nixfiles.features.opencloud.ocr.nixos =
    {
      config,
      pkgs,
      ...
    }:
    {
      imports = [ inputs.opencloud-ocr.nixosModules.default ];

      clan.core.vars.generators.opencloud-ocr = {
        dependencies = [ "opencloud" ];
        files.envfile.restartUnits = [ "opencloud-ocr.service" ];
        runtimeInputs = [ pkgs.gnugrep ];
        script = ''
          grep -E '^OC_SERVICE_ACCOUNT_(ID|SECRET)=' $in/opencloud/envfile > $out/envfile
        '';
      };

      services.opencloud-ocr = {
        enable = true;
        credentialsFile = config.clan.core.vars.generators.opencloud-ocr.files.envfile.path;
        languages = "deu+eng";
      };
    };
}

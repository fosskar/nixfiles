# device config -> json for apply.uc, plus the renderer that adds secrets
{ pkgs, lib }:
let
  octal = s: lib.foldl' (acc: d: acc * 8 + lib.toInt d) 0 (lib.stringToCharacters s);

  # usage: openwrt-render <config.json> <secrets.json> plan|apply [overrides-json]
  # prints the ucode program; ROOT_PASSWORD_HASH sets the root password hash
  render = pkgs.writeShellApplication {
    name = "openwrt-render";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.jq
    ];
    text = ''
      overrides=''${4:-}
      [ -n "$overrides" ] || overrides='{}'
      cfg=$(ROOT_PASSWORD_HASH=''${ROOT_PASSWORD_HASH:-} jq -nc \
        --slurpfile c "$1" --slurpfile s "$2" --arg mode "$3" --argjson overrides "$overrides" \
        -f ${./render.jq})
      printf "'use strict';\nconst cfg = %s;\n" "$cfg"
      cat ${./apply.uc}
    '';
  };

  configJson =
    name: device:
    let
      validateSettings = lib.mapAttrs (
        conf: sections:
        lib.mapAttrs (
          secName: sec:
          if builtins.isList sec then
            lib.imap0 (
              i: item:
              if !(builtins.isAttrs item) || (item._type or null) != secName then
                throw "device ${name}: uci.settings.${conf}.${secName}[${toString i}] must be an attrset with _type = \"${secName}\""
              else
                item
            ) sec
          else if !(builtins.isAttrs sec) || !(sec ? _type) || !(builtins.isString sec._type) then
            throw "device ${name}: uci.settings.${conf}.${secName} must be an attrset with string _type"
          else
            sec
        ) sections
      );
      settings = validateSettings device.uci.settings;
    in
    pkgs.writeText "openwrt-${name}.json" (
      builtins.toJSON {
        packages = lib.unique device.packages;
        remove_packages = lib.unique device.removePackages;
        external_packages = map (p: {
          inherit (p) name;
          check = if p.checkCommand != "" then p.checkCommand else "apk info -e ${lib.escapeShellArg p.name}";
          install = p.installCommand;
        }) device.externalPackages;
        disable_services = lib.unique device.disableServices;
        files = lib.mapAttrsToList (
          path: f:
          if !lib.hasPrefix "/" path then
            throw "device ${name}: files key \"${path}\" must be an absolute path"
          else
            {
              inherit path;
              inherit (f) content;
              restart = lib.unique f.restart;
              mode = octal f.mode;
            }
        ) device.files;
        root_password_secret = device.rootPasswordSecret;
        uci = {
          inherit settings;
          delete = lib.unique device.uci.delete;
          exclusive = map (
            c: if settings ? ${c} then c else throw "device ${name}: uci.exclusive ${c} is not in uci.settings"
          ) (lib.unique device.uci.exclusive);
        };
      }
    );
in
{
  inherit render configJson;
}

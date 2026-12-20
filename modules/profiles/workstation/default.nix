{ inputs, ... }:
{
  nixfiles.profiles.workstation = {
    features = {
      audio = true;
      bluetooth = true;
      dev-host = true;
      fonts = true;
      i2c = true;
      keyring = true;
      localsend = true;
      luciole = true;
      networkmanager = true;
      nix-access-tokens = true;
      printing = true;
      scx = true;
      tpm = true;
      umbriel = true;
    };
    nixos = {
      imports = [ inputs.srvos.nixosModules.desktop ];
    };
  };
}

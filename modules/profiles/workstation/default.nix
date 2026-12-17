{ inputs, ... }:
{
  nixfiles.profiles.workstation = {
    features = {
      audio = true;
      bluetooth = true;
      fonts = true;
      hcloud = true;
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
      yubikey = true;
    };
    nixos = {
      imports = [ inputs.srvos.nixosModules.desktop ];
    };
  };
}

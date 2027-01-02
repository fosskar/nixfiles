{
  lib,
  nixfiles,
  self,
  ...
}:
let
  piRoamKeyPath = self + "/vars/per-machine/nixworker/pi-roam-ssh/id_mldsa44_ed25519.pub/value";
in
{
  flake.clan.inventory.instances = {
    emergency-access = {
      module = {
        name = "emergency-access";
        input = "clan-core";
      };
      roles.default.tags = [ "nixos" ];
    };

    sshd = {
      module = {
        name = "sshd";
        input = "clan-core";
      };
      roles.server = {
        tags = [ "all" ];
        extraModules = [
          {
            # order sshd-keygen after bunker-file-* so it doesn't race the deployed host key
            clan.core.vars.generators.openssh.files."ssh.id_ed25519".restartUnits = [
              "sshd-keygen.service"
            ];
          }
        ];
        settings = {
          authorizedKeys = {
            simon = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAID3AsDe157avF+iFa1TavZHwjDpugyePDqJ6gaRNzGIA openpgp:0xDA6712BE";
            simon-piv = "ecdsa-sha2-nistp256 AAAAE2VjZHNhLXNoYTItbmlzdHAyNTYAAAAIbmlzdHAyNTYAAABBBG7nahd/01skftk7ujmj2F2T8vzqUH/UWqQViSz7XEVaQbPIEYTwR6V/TpFx54wKlzJA75BDV+fHIBJsmhNzd3U=";
            simon-phone = "ecdsa-sha2-nistp256 AAAAE2VjZHNhLXNoYTItbmlzdHAyNTYAAAAIbmlzdHAyNTYAAABBBA4qpyAJl0h2gsRP1vLiCjuo+SCXwJ24jEMviE6tMouu/pR+3lnuG+RRNqaZ3MpeiahOYnbZxDK7hsTY9VlA1Mk=";
          }
          // lib.optionalAttrs (builtins.pathExists piRoamKeyPath) {
            pi-roam = lib.removeSuffix "\n" (builtins.readFile piRoamKeyPath);
          };
          certificate.searchDomains = [
            "lan"
            "local"
            nixfiles.domains.local
          ];
        };
      };
      roles.client.tags = [ "all" ];
    };

    root-user = {
      module = {
        name = "users";
        input = "clan-core";
      };
      roles.default.tags = [ "all" ];
      roles.default.settings = {
        user = "root";
        prompt = true;
        share = true;
      };
    };

    simon-user = {
      module = {
        name = "users";
        input = "clan-core";
      };

      roles.default = {
        machines."desktop" = { };
        machines."laptop" = { };
        settings = {
          user = "simon";
          share = true;
          groups = [
            "wheel"
            "input"
          ];
        };
      };
    };

    # headless dev user on nixworker; deliberately per-machine password (not share=true)
    workspace-user = {
      module = {
        name = "users";
        input = "clan-core";
      };

      roles.default = {
        machines."nixworker" = { };
        settings = {
          user = "simon";
          groups = [ "wheel" ];
          openssh.authorizedKeys.keys = [
            "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAID3AsDe157avF+iFa1TavZHwjDpugyePDqJ6gaRNzGIA openpgp:0xDA6712BE"
            "ecdsa-sha2-nistp256 AAAAE2VjZHNhLXNoYTItbmlzdHAyNTYAAAAIbmlzdHAyNTYAAABBBG7nahd/01skftk7ujmj2F2T8vzqUH/UWqQViSz7XEVaQbPIEYTwR6V/TpFx54wKlzJA75BDV+fHIBJsmhNzd3U="
            "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIMrLx75Wq6NNCZrKdTRMCs2dD9TJ61WYVwRRqBRpofpd"
            "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIEgzEmF5ShOwD/c0KohR2SvNoDqmkhffcSPCw0w6WBuC"
            # phonetpm
            "ecdsa-sha2-nistp256 AAAAE2VjZHNhLXNoYTItbmlzdHAyNTYAAAAIbmlzdHAyNTYAAABBBA4qpyAJl0h2gsRP1vLiCjuo+SCXwJ24jEMviE6tMouu/pR+3lnuG+RRNqaZ3MpeiahOYnbZxDK7hsTY9VlA1Mk="
          ];
        };
      };
    };

    clan-cache = {
      module = {
        name = "trusted-nix-caches";
        input = "clan-core";
      };
      roles.default.tags = [ "all" ];
    };
  };
}

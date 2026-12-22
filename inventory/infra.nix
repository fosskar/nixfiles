{
  nixfiles,
  ...
}:
{
  flake.clan.inventory.instances = {
    garage = {
      module = {
        name = "garage";
        input = "self";
      };
      roles.node.settings.buckets = {
        backup = { };
        buzz-media = { };
        # protomaps basemap for grid; public via netbird-proxy (:3902)
        maps = {
          website = true;
          # protomaps-cors sets the bucket cors rules with this key
          owner = true;
          aliases = [
            "maps.${nixfiles.domains.public}"
            "maps.${nixfiles.domains.local}"
          ];
        };
        # niks3 binary cache; public niks3.<public> maps here so only reads leave the mesh
        niks3-cache = {
          website = true;
          aliases = [
            "nixworker.s"
            "nixworker.lan"
            "nixworker.nb.${nixfiles.domains.public}"
            "niks3.${nixfiles.domains.public}"
          ];
        };
      };
      # rpc over the lan: yggdrasil caps the 10g link between the two nodes
      roles.node.machines = {
        "nixbox".settings = {
          capacity = "1T";
          dataPath = "/tank/apps/garage";
          metaPath = "/var/lib/garage-meta";
          ui.enable = true;
          rpcAddr = nixfiles.hosts.nixbox.lan;
        };
        "nixworker".settings = {
          capacity = "1T";
          rpcAddr = nixfiles.hosts.nixworker.lan;
        };
      };
    };

    nix-grpc-store = {
      module = {
        name = "nix-grpc-store";
        input = "self";
      };
      roles = {
        # aarch64 through binfmt emulation (boot.binfmt.emulatedSystems on nixworker)
        builder.machines."nixworker".settings = {
          systems = [
            "x86_64-linux"
            "aarch64-linux"
          ];
          # root on the public edge must not become a trusted nix user on the builder
          writeOnlyClients = [ "gateway" ];
        };
        client.tags = [ "all" ];
      };
    };

    harmonia = {
      module = {
        name = "harmonia";
        input = "self";
      };
      roles = {
        server.machines."nixworker" = { };
        client.tags = [ "all" ];
      };
    };

    niks3 = {
      module = {
        name = "niks3";
        input = "self";
      };
      roles = {
        server.machines."nixworker" = { };
        client.tags = [ "all" ];
      };
    };
  };
}

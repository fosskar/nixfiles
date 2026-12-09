{
  flake.modules.nixos.k3sSingle =
    {
      options,
      lib,
      pkgs,
      ...
    }:
    {
      config = {
        services.k3s = {
          enable = true;
          role = "server";
          # caddy owns 80/443 on the host; klipper-lb and traefik would fight for them
          disable = [
            "traefik"
            "servicelb"
          ];
          extraFlags = [
            "--write-kubeconfig=/var/lib/rancher/k3s/k3s.yaml"
          ];
        };

        environment.systemPackages = [
          pkgs.fluxcd
          pkgs.kubectl
        ];

        environment.variables.KUBECONFIG = "/var/lib/rancher/k3s/k3s.yaml";

        # keep k3s node password in /var/lib (persisted) instead of ephemeral /etc
        systemd.tmpfiles.rules = [
          "d /var/lib/rancher/node 0700 root root -"
          "L+ /etc/rancher/node - - - - /var/lib/rancher/node"
        ];
      }
      // lib.optionalAttrs (options ? preservation) {
        preservation.preserveAt."/persist".directories = [
          "/var/lib/rancher"
        ];
      };
    };
}

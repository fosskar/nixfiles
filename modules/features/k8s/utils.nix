_: {
  nixfiles.features.k8s.includes.k8s = {
    k9s = true;
    sofka = true;
    utils = true;
  };

  nixfiles.features.k8s.utils.homeManager =
    { pkgs, ... }:
    {
      home.packages = [
        (pkgs.wrapHelm pkgs.kubernetes-helm {
          plugins = [
            pkgs.kubernetes-helmPlugins.helm-diff
            pkgs.kubernetes-helmPlugins.helm-secrets
          ];
        })
        pkgs.kubectl
        pkgs.kubecolor
        pkgs.kubectx
        pkgs.kubelogin
        pkgs.kubeseal
        pkgs.talosctl
        pkgs.clusterctl
        pkgs.fluxcd

        pkgs.stern
        pkgs.kubectl-tree
        pkgs.kubectl-view-secret

        pkgs.kubeconform
        pkgs.rakkess
        pkgs.kubectl-node-shell
      ];

      home.shellAliases = {
        k = "kubecolor";
        kc = "kubectx";
        kn = "kubens";
        ks = "kubeseal";
        kubectl = "kubecolor";
        kcs = "kubectl config use-context $(kubectl config get-contexts --output=name | fzf)";
      };
    };
}

{
  #   talosctl gen config playground https://10.20.2.2:6443 --config-patch @/etc/talos-vm/patch.yaml
  #   talosctl apply-config --insecure -n 10.20.2.2 --file controlplane.yaml
  #   talosctl bootstrap -n 10.20.2.2 -e 10.20.2.2
  #   talosctl kubeconfig -n 10.20.2.2 -e 10.20.2.2
  #
  # remote: talos api kube-<host>.<domain>:50000, kube api kube-<host>.<domain>:16443
  flake.modules.nixos.talosVm =
    {
      config,
      flake-self,
      options,
      lib,
      pkgs,
      ...
    }:
    let
      iso = pkgs.local.talos-metal-iso.src;
      stateDir = "/var/lib/talos-vm";
      diskSize = "60G";
      talosconfig = "${stateDir}/talosconfig";
      bridge = "talosbr0";
      tap = "talos0";
      hostIp = "10.20.2.1";
      vmIp = "10.20.2.2";
      vmMac = "52:54:00:74:61:6c";
      vmHostname = "kube-${config.networking.hostName}";
      vmFqdn = "${vmHostname}.${flake-self.domains.local}";
      configPatch = pkgs.writeText "talos-patch.yaml" ''
        machine:
          install:
            disk: /dev/vda
          certSANs:
            - ${vmFqdn}
        cluster:
          allowSchedulingOnControlPlanes: true
          apiServer:
            certSANs:
              - ${vmFqdn}
        ---
        apiVersion: v1alpha1
        kind: HostnameConfig
        auto: "off"
        hostname: ${vmHostname}
      '';
    in
    {
      config = {
        systemd.network = {
          netdevs = {
            "10-${bridge}".netdevConfig = {
              Name = bridge;
              Kind = "bridge";
            };
            "11-${tap}" = {
              netdevConfig = {
                Name = tap;
                Kind = "tap";
              };
              tapConfig = {
                User = "root";
                Group = "root";
              };
            };
          };
          networks = {
            "10-${bridge}" = {
              matchConfig.Name = bridge;
              networkConfig = {
                Address = "${hostIp}/24";
                ConfigureWithoutCarrier = true;
                DHCPServer = true;
              };
              dhcpServerConfig = {
                EmitDNS = true;
                DNS = builtins.head config.networking.nameservers;
              };
              dhcpServerStaticLeases = [
                {
                  MACAddress = vmMac;
                  Address = vmIp;
                }
              ];
            };
            "11-${tap}" = {
              matchConfig.Name = tap;
              networkConfig.Bridge = bridge;
            };
          };
        };

        networking.nat = {
          enable = true;
          externalInterface = config.networking.defaultGateway.interface;
          internalInterfaces = [ bridge ];
          # yggdrasil owns 6443 on the host address
          forwardPorts = [
            {
              sourcePort = 16443;
              destination = "${vmIp}:6443";
              proto = "tcp";
            }
            {
              sourcePort = 50000;
              destination = "${vmIp}:50000";
              proto = "tcp";
            }
          ];
        };

        networking.firewall.interfaces.${bridge}.allowedUDPPorts = [ 67 ];

        # private ranges dropped so playground workloads cannot walk the lan.
        # own table: extraForwardRules is only rendered with filterForward,
        # which would also start filtering podman and netbird forwarding
        networking.nftables.tables.talos-vm-forward = {
          family = "inet";
          content = ''
            chain forward {
              type filter hook forward priority filter; policy accept;
              iifname "${bridge}" meta nfproto ipv6 drop
              oifname "${bridge}" tcp dport { 6443, 50000 } accept
              iifname "${bridge}" ip daddr ${builtins.head config.networking.nameservers} udp dport 53 accept
              iifname "${bridge}" ip daddr ${builtins.head config.networking.nameservers} tcp dport 53 accept
              iifname "${bridge}" ip daddr { 10.0.0.0/8, 172.16.0.0/12, 192.168.0.0/16, 100.64.0.0/10, 169.254.0.0/16 } drop
              iifname "${bridge}" accept
              oifname "${bridge}" ct state established,related accept
              oifname "${bridge}" drop
            }
          '';
        };

        systemd.services.talos-vm = {
          description = "talos kubernetes playground vm";
          wantedBy = [ "multi-user.target" ];
          after = [ "network.target" ];
          preStart = ''
            if [ ! -f ${stateDir}/disk.qcow2 ]; then
              ${lib.getExe' pkgs.qemu_kvm "qemu-img"} create -f qcow2 ${stateDir}/disk.qcow2 ${diskSize}
            fi
            # grow-only: qemu-img refuses to shrink without --shrink, so a
            # lowered diskSize fails the unit instead of eating the disk
            ${lib.getExe' pkgs.qemu_kvm "qemu-img"} resize ${stateDir}/disk.qcow2 ${diskSize}
          '';
          serviceConfig = {
            StateDirectory = "talos-vm";
            # talosconfig, controlplane.yaml and the vm disk hold cluster secrets
            StateDirectoryMode = "0700";
            ExecStart = lib.concatStringsSep " " [
              (lib.getExe' pkgs.qemu_kvm "qemu-system-x86_64")
              "-machine q35,accel=kvm"
              "-cpu host"
              "-smp 8"
              "-m 16384"
              "-nographic"
              "-drive file=${stateDir}/disk.qcow2,if=virtio,format=qcow2"
              "-cdrom ${iso}"
              "-boot order=cd"
              "-netdev tap,id=net0,ifname=${tap},script=no,downscript=no"
              "-device virtio-net-pci,netdev=net0,mac=${vmMac}"
              "-device virtio-rng-pci"
            ];
            Restart = "on-failure";
            MemoryMax = "18G";
            CPUQuota = "900%";
            CPUWeight = 20;
          };
        };

        # manual trigger after patch changes: systemctl start talos-vm-config
        systemd.services.talos-vm-config = {
          unitConfig.ConditionPathExists = talosconfig;
          serviceConfig.Type = "oneshot";
          script = ''
            exec ${lib.getExe pkgs.talosctl} --talosconfig ${talosconfig} \
              -n ${vmIp} -e ${vmIp} patch machineconfig --patch @${configPatch}
          '';
        };

        # gen config leaves the talos api endpoint empty; stamp it from vmIp so
        # talosctl works without -n/-e
        systemd.services.talos-vm-clientconfig = {
          wantedBy = [ "multi-user.target" ];
          after = [ "talos-vm.service" ];
          unitConfig.ConditionPathExists = talosconfig;
          serviceConfig.Type = "oneshot";
          script = ''
            ${lib.getExe pkgs.talosctl} --talosconfig ${talosconfig} config endpoint ${vmIp}
            ${lib.getExe pkgs.talosctl} --talosconfig ${talosconfig} config node ${vmIp}
          '';
        };

        # --- backup ---

        # a running vm's qcow2 is torn if copied, so quiesce and take the whole
        # state dir: the disk carries node-local volume data that no etcd
        # snapshot holds, and secrets.yaml is cluster pki the config cannot
        # regenerate. the etcd snapshot is taken first, while the api is still
        # up, and rides along for a granular restore into a fresh vm.
        clan.core.state.talos-vm = {
          folders = [ "/var/backup/talos-vm" ];
          preBackupScript = ''
            export PATH=${
              lib.makeBinPath [
                pkgs.talosctl
                pkgs.rsync
                pkgs.coreutils
                pkgs.systemd
              ]
            }
            mkdir -p /var/backup/talos-vm
            active=""
            if systemctl is-active --quiet talos-vm.service; then
              active=talos-vm.service
            fi
            # a stopped vm has nothing to snapshot; a running one that fails to
            # answer is a real error and must fail the job
            if [ -n "$active" ]; then
              talosctl --talosconfig ${talosconfig} -n ${vmIp} -e ${vmIp} \
                etcd snapshot /var/backup/talos-vm/etcd.snapshot
            fi
            restart() {
              if [ -n "$active" ]; then
                systemctl start --no-block $active
              fi
            }
            trap restart EXIT
            if [ -n "$active" ]; then
              systemctl stop $active
            fi
            rsync -a --delete --exclude=etcd.snapshot \
              ${stateDir}/ /var/backup/talos-vm/
          '';
        };

        environment.systemPackages = [
          pkgs.talosctl
          pkgs.kubectl
          pkgs.fluxcd
        ];

        environment.variables.TALOSCONFIG = talosconfig;

        environment.etc."talos-vm/patch.yaml".source = configPatch;
      }
      // lib.optionalAttrs (options ? preservation) {
        preservation.preserveAt."/persist".directories = [
          {
            directory = stateDir;
            mode = "0700";
          }
        ];
      };
    };
}

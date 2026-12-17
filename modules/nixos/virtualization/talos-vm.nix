{
  # bootstrap: talosctl gen config --config-patch @/etc/talos-vm/patch.yaml, apply-config, bootstrap, kubeconfig (remote: :50000, :16443)
  nixfiles.features.talosVm.nixos =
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
      # yggdrasil owns 6443 on the host address
      kubePort = 16443;
      talosPort = 50000;
      dns = builtins.head config.networking.nameservers;
      mkProxy = name: listenPort: targetPort: {
        sockets."talos-vm-${name}-proxy" = {
          wantedBy = [ "sockets.target" ];
          socketConfig = {
            ListenStream = toString listenPort;
            FreeBind = true;
          };
        };
        services."talos-vm-${name}-proxy" = {
          after = [ "talos-vm.service" ];
          serviceConfig = {
            ExecStart = "${config.systemd.package}/lib/systemd/systemd-socket-proxyd --exit-idle-time=5m ${vmIp}:${toString targetPort}";
            DynamicUser = true;
            PrivateTmp = true;
          };
        };
      };
      kubeProxy = mkProxy "kube" kubePort 6443;
      talosProxy = mkProxy "talos" talosPort 50000;
      configPatch = pkgs.writeText "talos-patch.yaml" ''
        machine:
          install:
            disk: /dev/vda
          certSANs:
            - ${vmFqdn}
        cluster:
          allowSchedulingOnControlPlanes: true
          controlPlane:
            endpoint: https://${vmFqdn}:${toString kubePort}
            localAPIServerPort: 6443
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
                DNS = dns;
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
        };

        networking.firewall = {
          allowedTCPPorts = [
            kubePort
            talosPort
          ];
          interfaces.${bridge}.allowedUDPPorts = [ 67 ];
        };

        # block lan from playground; own table avoids filterForward affecting podman/netbird
        networking.nftables.tables.talos-vm-forward = {
          family = "inet";
          content = ''
            chain forward {
              type filter hook forward priority filter; policy accept;
              iifname "${bridge}" meta nfproto ipv6 drop
              iifname "${bridge}" ip daddr ${dns} meta l4proto { udp, tcp } th dport 53 accept
              iifname "${bridge}" ip daddr { 10.0.0.0/8, 172.16.0.0/12, 192.168.0.0/16, 100.64.0.0/10, 169.254.0.0/16 } drop
              iifname "${bridge}" accept
              oifname "${bridge}" ct state established,related accept
              oifname "${bridge}" drop
            }
          '';
        };

        systemd.sockets = kubeProxy.sockets // talosProxy.sockets;

        systemd.services =
          kubeProxy.services
          // talosProxy.services
          // {
            talos-vm = {
              description = "talos kubernetes playground vm";
              wantedBy = [ "multi-user.target" ];
              after = [ "network.target" ];
              # avoid rebooting the live cluster on qemu or unused installer iso bumps
              restartIfChanged = false;
              preStart = ''
                if [ ! -f ${stateDir}/disk.qcow2 ]; then
                  ${lib.getExe' pkgs.qemu_kvm "qemu-img"} create -f qcow2 ${stateDir}/disk.qcow2 ${diskSize}
                fi
                # grow-only; lowering diskSize fails instead of shrinking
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
                  "-drive file=${stateDir}/disk.qcow2,if=virtio,format=qcow2,discard=unmap"
                  "-cdrom ${iso}"
                  "-boot order=cd"
                  "-netdev tap,id=net0,ifname=${tap},script=no,downscript=no"
                  "-device virtio-net-pci,netdev=net0,mac=${vmMac}"
                  "-device virtio-rng-pci"
                  "-device virtio-balloon-pci"
                ];
                Restart = "on-failure";
                MemoryMax = "18G";
                CPUQuota = "900%";
                CPUWeight = 20;
              };
            };

            # manual trigger after patch changes: systemctl start talos-vm-config
            talos-vm-config = {
              unitConfig.ConditionPathExists = talosconfig;
              serviceConfig.Type = "oneshot";
              script = ''
                exec ${lib.getExe pkgs.talosctl} --talosconfig ${talosconfig} \
                  -n ${vmIp} -e ${vmIp} patch machineconfig --patch @${configPatch}
              '';
            };

            # gen config leaves endpoint empty; point at vmFqdn so talosconfig works locally and remotely
            talos-vm-clientconfig = {
              wantedBy = [ "multi-user.target" ];
              after = [ "talos-vm.service" ];
              unitConfig.ConditionPathExists = talosconfig;
              serviceConfig.Type = "oneshot";
              script = ''
                ${lib.getExe pkgs.talosctl} --talosconfig ${talosconfig} config endpoint ${vmFqdn}
                ${lib.getExe pkgs.talosctl} --talosconfig ${talosconfig} config node ${vmIp}
              '';
            };
          };

        # etcd snapshot while live, then stop vm for consistent qcow2 + secrets.yaml rsync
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
            # skip snapshot if stopped; fail job if running vm won't answer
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

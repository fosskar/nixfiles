{
  nixfiles.profiles.server.exports.grafana = [
    {
      dashboards = [
        {
          name = "audit";
          folder = "Security";
          options.path = ./audit.dashboard.json;
        }
      ];
    }
  ];

  nixfiles.profiles.server.nixos =
    { config, lib, ... }:
    {
      security.audit = {
        enable = true;
        # 1024 overflowed during boot on nixbox (371 events lost)
        backlogLimit = 8192;
        rules = [
          "-w /etc/passwd -p wa -k identity"
          "-w /etc/group -p wa -k identity"
          "-w /etc/shadow -p wa -k identity"
          "-w /etc/sudoers -p wa -k privilege"
          "-w /etc/ssh -p wa -k sshd"
          "-a always,exit -F arch=b64 -S init_module,finit_module,delete_module -k modules"
          # root commands from login sessions only (excludes unprivileged users and daemons)
          "-a always,exit -F arch=b64 -S execve -F auid!=unset -F euid=0 -k session_exec"
        ];
      };
      # claim kernel audit socket off printk; journald ships to victorialogs, skip local audit.log
      security.auditd = {
        enable = true;
        settings.write_logs = "no";
      };

      # upstream unit runs before mounts and /etc/passwd exist
      systemd.services.audit-rules-nixos.after = [
        "local-fs.target"
        "userborn.service"
      ];
      # local-fs.target skips nofail mounts; one missing watch path flushes all rules
      systemd.services.audit-rules-nixos.unitConfig.WantsMountsFor = lib.concatMap (
        rule:
        let
          match = builtins.match "(-w ([^ ]+)|.*-F (path|dir)=([^ ]+)).*" rule;
        in
        lib.optional (match != null) (
          if lib.elemAt match 1 != null then lib.elemAt match 1 else lib.elemAt match 3
        )
      ) config.security.audit.rules;
    };
}

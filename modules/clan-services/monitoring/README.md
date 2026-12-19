## Usage

```nix
inventory.instances = {
  monitoring = {
    module = {
      name = "monitoring";
      input = "self";
    };
    roles.server.machines."nixbox".settings = {
      extraTelegrafTargets = [ "openwrt.lan:9273" ];
    };
    roles.client.tags = [ "server" ];
  };
};
```

The server machine must also hold the client role. The server is monitored as an
ordinary client, over `127.0.0.1`. An assertion fails the build when the server
machine has no client role.

## Overview

`monitoring` provides central metrics/log storage with Telegraf, VictoriaMetrics, VictoriaLogs, and Grafana.

The instance requires exactly one server machine. `manifest.constraints` enforces this.

Server role:

- imports repo monitoring modules for exporters, Grafana, VictoriaLogs, and VictoriaMetrics
- builds VictoriaMetrics scrape configs from client role assignments
- adds the `external-telegraf` scrape job for `extraTelegrafTargets`
- opens the VictoriaLogs port on `ygg`
- enables Grafana and ZFS exporter

This service provisions no dashboards or alert rules. The feature that produces the data declares them. The standard cross-host path is `exports.grafana`: `modules/features/services/monitoring/collector.nix` collects the exports from all hosts into `services.grafana.provision` on the Grafana host.

These contributors set `services.grafana.provision` directly and must run on the monitoring server:

- `nixfiles.features.router-monitoring` (`modules/features/services/monitoring/router.nix`): router dashboard and alert rules for the `extraTelegrafTargets` data
- the `ups` `primary` role: UPS dashboard and alert rules

Client role:

- imports the Telegraf module
- exposes a Prometheus client output on `listenPort`
- uploads the journal to VictoriaLogs on the server machine
- opens the Telegraf port on `ygg` for non-server machines

## Settings

### `server`

- `retentionPeriod`: VictoriaMetrics retention in months. defaults to `3`.
- `logRetentionPeriod`: VictoriaLogs retention. defaults to `30d`.
- `certificateSources`: TLS endpoints (`https://host:port`) for telegraf to check certificate expiry on, reported as `x509_cert_*`.
- `extraTelegrafTargets`: extra Telegraf Prometheus endpoints, as `host:port`.
- `exporter.zfs.enable`: enable ZFS exporter when ZFS is enabled. defaults to `true`.

Scrape jobs for `extraTelegrafTargets` label the host `machine`, like clan
clients, and set `source = "external"`.

### `client`

- `listenPort`: listen port of the Telegraf Prometheus client. defaults to `9273`.
- `host`: override the scrape host for this client. when unset, the server
  machine uses `127.0.0.1` and every other machine uses `<machine>.<clan-domain>`.

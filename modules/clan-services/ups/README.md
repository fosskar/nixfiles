## Usage

```nix
inventory.instances = {
  ups = {
    module = {
      name = "ups";
      input = "self";
    };
    roles = {
      primary.machines."nixbox" = { };
      secondary.machines."nixworker" = { };
    };
  };
};
```

## Roles

- `primary`: the machine with the UPS data cable (USB). Runs the configured NUT
  driver (defaults: `usbhid-ups`, Eaton Ellipse PRO `0463:FFFF`, name
  `eaton-ellipse`), `upsd` in `netserver` mode (listens on `::` plus `127.0.0.1`
  for the local telegraf poller; the firewall opens 3493 on the yggdrasil `ygg`
  interface only) and the primary `upsmon`. Declares a gatus TCP probe on
  `<primary>.<clan-domain>:3493`. Provisions the UPS Grafana dashboard and alert
  rules (`ups.dashboard.json`, `ups.alerts.json`). Shuts down last and powers off
  the UPS outlets.
- `secondary`: a machine drawing power from the same UPS but without a data
  cable. Runs `upsmon` in `netclient` mode, monitors the primary over the
  yggdrasil mesh (`<upsName>@<primary>.<clan-domain>`) with `powerValue = 1`, and shuts
  itself down on low battery before the primary kills the outlets.

## Hardware

Eaton Ellipse PRO. Only the COM/USB cable carries UPS telemetry; it lives on the
primary. The chassis RJ45 `IN`/`OUT` ports are data-line surge passthrough, not a
network management interface, so the UPS is not reachable over IP.

## Secrets

Each `upsd` user has its own password:

- `upsmon` (`primary`): the local primary `upsmon`, password from the
  per-machine `ups-primary` generator.
- `upsmon-secondary` (`secondary`): used by every secondary, password from the
  shared `ups` generator (`share = true`). Both roles define that generator.

Secondaries never get the primary password. They cannot trigger a forced
shutdown (FSD). Regenerate with `clan vars generate` after first deploy.

## Dumb loads on the UPS (e.g. network switch)

Devices on the UPS that cannot run `upsmon` (switches, modems) need no
configuration. They keep running on battery and only lose power when the primary
powers off the UPS outlets at the end of the shutdown sequence.

A secondary whose mesh link to the primary runs _through_ such a switch stays
correct because of the shutdown order: secondaries shut down first, then the
primary issues FSD and cuts the outlets. By the time the switch loses power, the
secondaries are already down, so they never lose the monitoring link while still
running.

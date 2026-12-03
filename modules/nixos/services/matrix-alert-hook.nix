_: {
  flake.modules.nixos.matrixAlertHook =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      listenAddress = "127.0.0.1";
      listenPort = 9088;
      matrixPort =
        if config.services.matrix-continuwuity.enable then
          lib.head config.services.matrix-continuwuity.settings.global.port
        else
          6167;
      matrixServerName =
        if config.services.matrix-continuwuity.enable then
          config.services.matrix-continuwuity.settings.global.server_name
        else
          "fosskar.de";
      messageTemplate = pkgs.writeText "matrix-alert-message.html.tmpl" ''
        <p>
        {{ if eq .Status "firing" }}🔥 <strong>FIRING</strong>{{ else if eq .Status "resolved" }}✅ <strong>RESOLVED</strong>{{ else }}<strong>{{ .Status }}</strong>{{ end }}
        — <strong>{{ .Labels.alertname }}</strong>
        {{- $hostKey := "" }}
        {{- if index .Labels "machine" }}{{ $hostKey = "machine" }}{{ end }}
        {{- if index .Labels "host" }}{{ $hostKey = "host" }}{{ end }}
        {{- if index .Labels "_HOSTNAME" }}{{ $hostKey = "_HOSTNAME" }}{{ end }}
        {{- with $hostKey }} on <strong>{{ index $.Labels . }}</strong>{{ end }}
        </p>
        {{ with .Annotations.summary }}<p>{{ . }}</p>{{ end }}
        {{ with .Annotations.description }}<p>{{ . }}</p>{{ end }}
        {{- $labels := "" }}
        {{- range $name, $value := .Labels }}
        {{- if and (ne $name "alertname") (ne $name "grafana_folder") (ne $name $hostKey) }}
        {{- if $labels }}{{ $labels = printf "%s, %s=%s" $labels $name $value }}{{ else }}{{ $labels = printf "%s=%s" $name $value }}{{ end }}
        {{- end }}{{ end }}
        {{- with $labels }}<p><code>{{ . }}</code></p>{{ end }}
        {{ with .GeneratorURL }}<p><a href="{{ . }}">Open alert in Grafana</a></p>{{ end }}
      '';
    in
    {
      clan.core.vars.generators.matrix-alert-hook = {
        prompts.access-token = {
          description = "Matrix access token for @alerts:${matrixServerName}";
          type = "hidden";
        };
        files.env = { };
        script = ''
          printf 'MX_TOKEN=%s\n' "$(cat "$prompts/access-token")" > "$out/env"
        '';
      };

      systemd.services.matrix-alert-hook = {
        description = "Forward alert webhooks to Matrix";
        wantedBy = [ "multi-user.target" ];
        # the hook exits when the homeserver is unreachable at startup
        after = [
          "network-online.target"
        ]
        ++ lib.optional config.services.matrix-continuwuity.enable "continuwuity.service";
        wants = [
          "network-online.target"
        ]
        ++ lib.optional config.services.matrix-continuwuity.enable "continuwuity.service";
        environment = {
          HTTP_ADDRESS = listenAddress;
          HTTP_PORT = toString listenPort;
          # the homeserver runs on this host; the public url would route alerts
          # through gateway and netbird, which may be what is failing
          MX_HOMESERVER = "http://127.0.0.1:${toString matrixPort}";
          MX_ID = "@alerts:${matrixServerName}";
          MX_ROOMID = "!V9AbNBfBhczqH2WRQr_0wAT6q6ycq7tfSFuw9nM7t3s";
          MX_MSG_TEMPLATE = messageTemplate;
        };
        serviceConfig = {
          DynamicUser = true;
          EnvironmentFile = config.clan.core.vars.generators.matrix-alert-hook.files.env.path;
          ExecStart = "${pkgs.matrix-hook}/bin/matrix-hook";
          Restart = "on-failure";
          RestartSec = 5;
          NoNewPrivileges = true;
          PrivateTmp = true;
          ProtectHome = true;
          ProtectSystem = "strict";
        };
      };
    };
}

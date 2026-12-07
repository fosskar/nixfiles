let
  port = 8123;
in
{
  flake.modules.nixos.homeAssistant =
    {
      config,
      flake-self,
      lib,
      pkgs,
      ...
    }:
    let
      localHost = "ha.${flake-self.domains.local}";
      configDir = config.services.home-assistant.configDir;
      yaml = pkgs.formats.yaml { };
      rooms = import ./_rooms.nix;
      # rooms whose trv schedule is edited through helpers on the climate dashboard
      heatingRooms = builtins.filter (room: room ? thermostat) rooms;
      # id -> { name, sensor }; feeds the ventilation hint on the climate dashboard
      humidityPlaces = {
        outdoor = {
          name = "Outdoor";
          sensor = "sensor.openweathermap";
        };
      }
      // lib.listToAttrs (
        map (room: {
          name = room.id;
          value = {
            inherit (room) name sensor;
          };
        }) rooms
      );
      dashboardArgs = {
        inherit rooms;
        localDomain = flake-self.domains.local;
      };
      # url path -> dashboard; contents in ./_dashboards
      dashboards = {
        dashboard-overview = {
          title = "Overview";
          icon = "mdi:home";
          file = ./_dashboards/overview.nix;
        };
        dashboard-home = {
          title = "Home-Server";
          icon = "mdi:server";
          file = ./_dashboards/home-server.nix;
        };
        dashboard-roboclean = {
          title = "RoboClean";
          icon = "mdi:robot-vacuum";
          file = ./_dashboards/roboclean.nix;
        };
        dashboard-climate = {
          title = "Climate";
          icon = "mdi:home-thermometer";
          file = ./_dashboards/climate.nix;
        };
        dashboard-weather = {
          title = "Weather";
          icon = "mdi:weather-cloudy";
          file = ./_dashboards/weather.nix;
        };
        internet-security = {
          title = "Internet Security";
          icon = "mdi:shield-check";
          require_admin = true;
          file = ./_dashboards/internet-security.nix;
        };
      };
      renderDashboard =
        file:
        let
          content = import file;
        in
        if builtins.isFunction content then content dashboardArgs else content;
    in
    {
      services.home-assistant = {
        enable = true;

        # integrations configured in the ui whose python dependencies default_config
        # does not already pull in
        extraComponents = [
          "default_config"
          "met"
          "adguard"
          "androidtv_remote"
          "apple_tv"
          # radicale through the opencloud proxy; log in with an opencloud app token
          "caldav"
          "cast"
          # usb discovery loads the sky_connect flow for the zbt-1 before checking ignore entries
          "homeassistant_sky_connect"
          # zeroconf loads the ipp flow for the lan printer before checking ignore entries
          "ipp"
          # conversation agent on the llama-cpp server (https://llama-cpp.<local domain>/v1)
          "llama_cpp"
          "mqtt"
          "nina"
          "openweathermap"
          "roborock"
          "tasmota"
          "trmnl"
        ];

        # avoids aiohttp_fast_zlib falling back to slow stdlib zlib
        extraPackages = ps: [ ps.zlib-ng ];

        customComponents = [
          pkgs.home-assistant-custom-components.auth_oidc
        ];

        customLovelaceModules = [
          pkgs.home-assistant-custom-lovelace-modules.bubble-card
          pkgs.home-assistant-custom-lovelace-modules.button-card
          pkgs.home-assistant-custom-lovelace-modules.mini-graph-card
          pkgs.home-assistant-custom-lovelace-modules.weather-radar-card
          pkgs.home-assistant-custom-lovelace-modules.xiaomi-vacuum-map-card
        ];

        themes = [
          pkgs.local.home-assistant-theme-frosted-glass
        ];

        config = {
          default_config = { };
          # the module copies time.timeZone (UTC on servers) here, which also locks the
          # general settings in the ui; keep the time zone managed in the ui
          homeassistant.time_zone = null;
          # reduce emmc write amplification and skip high-churn entities with no history value
          recorder = {
            commit_interval = 30;
            purge_keep_days = 10;
            exclude = {
              domains = [
                "automation"
                "script"
                "update"
              ];
              entity_globs = [
                "image.*"
                "number.*_external_temperature_input"
                "text.*_weekly_schedule_*"
              ];
              entities = [
                "sun.sun"
              ];
            };
          };
          # client registered with authelia in homeAssistantProxy
          auth_oidc = {
            client_id = "home-assistant";
            discovery_url = "https://auth.${flake-self.domains.public}/.well-known/openid-configuration";
            display_name = "Authelia";
            # the component defaults to the authentik group "admins"
            roles = {
              admin = "admin";
              user = "user";
            };
          };
          lovelace.dashboards = lib.mapAttrs (
            name: dashboard:
            removeAttrs dashboard [ "file" ]
            // {
              mode = "yaml";
              filename = "dashboards/${name}.yaml";
            }
          ) dashboards;
          template = [
            {
              # magnus formula: water vapour in g/m³ from temperature and relative humidity
              sensor = lib.mapAttrsToList (id: place: {
                name = "${place.name} Absolute Humidity";
                unique_id = "${id}_absolute_humidity";
                default_entity_id = "sensor.${id}_absolute_humidity";
                device_class = "absolute_humidity";
                state_class = "measurement";
                unit_of_measurement = "g/m³";
                availability = "{{ has_value('${place.sensor}_temperature') and has_value('${place.sensor}_humidity') }}";
                state = ''
                  {% set t = states('${place.sensor}_temperature') | float %}
                  {% set rh = states('${place.sensor}_humidity') | float %}
                  {{ (6.112 * e ** (17.67 * t / (t + 243.5)) * rh * 2.1674 / (273.15 + t)) | round(1) }}
                '';
              }) humidityPlaces;
              # opening the windows dries a room when the outdoor air holds at least 1 g/m³ less water
              binary_sensor = map (room: {
                name = "${room.name} Ventilate";
                unique_id = "${room.id}_ventilate";
                default_entity_id = "binary_sensor.${room.id}_ventilate";
                icon = "mdi:window-open-variant";
                availability = "{{ has_value('sensor.outdoor_absolute_humidity') and has_value('sensor.${room.id}_absolute_humidity') }}";
                state = "{{ states('sensor.outdoor_absolute_humidity') | float < states('sensor.${room.id}_absolute_humidity') | float - 1 }}";
              }) rooms;
            }
            {
              # forecasts are no longer state attributes; fetch them for the weather dashboard
              triggers = [
                {
                  trigger = "time_pattern";
                  minutes = "/15";
                }
                {
                  trigger = "homeassistant";
                  event = "start";
                }
              ];
              actions = [
                {
                  action = "weather.get_forecasts";
                  target.entity_id = "weather.forecast_home";
                  data.type = "hourly";
                  response_variable = "hourly";
                  continue_on_error = true;
                }
                {
                  action = "weather.get_forecasts";
                  target.entity_id = "weather.forecast_home";
                  data.type = "daily";
                  response_variable = "daily";
                  continue_on_error = true;
                }
              ];
              sensor = [
                {
                  name = "Rain Outlook";
                  unique_id = "rain_outlook";
                  default_entity_id = "sensor.rain_outlook";
                  icon = "mdi:weather-rainy";
                  availability = "{{ hourly is defined and 'weather.forecast_home' in hourly and daily is defined and 'weather.forecast_home' in daily }}";
                  state = ''
                    {% set ns = namespace(start=none, stop=none, total=0, kind='Rain') %}
                    {% for f in hourly['weather.forecast_home'].forecast[:12] %}
                      {% set mm = f.precipitation | float(0) %}
                      {% if mm >= 0.1 %}
                        {% if ns.start is none %}
                          {% set ns.start = f.datetime %}
                          {% set ns.kind = 'Snow' if f.condition in ['snowy', 'snowy-rainy'] else 'Rain' %}
                        {% endif %}
                        {% if ns.stop is none %}{% set ns.total = ns.total + mm %}{% endif %}
                      {% elif ns.start is not none and ns.stop is none %}
                        {% set ns.stop = f.datetime %}
                      {% endif %}
                    {% endfor %}
                    {% if ns.start is none %}
                      No rain in the next 12 hours
                    {% else %}
                      {% set start = as_datetime(ns.start) %}
                      {% set amount = ns.total | round(1) ~ ' mm' %}
                      {% if start <= now() %}
                        {{ ns.kind }} {{ 'until ' ~ as_local(as_datetime(ns.stop)).strftime('%H:%M') if ns.stop else 'for the next 12 hours' }}, {{ amount }}
                      {% else %}
                        {% set hours = ((start - now()).total_seconds() / 3600) | round(0) | int %}
                        {{ ns.kind }} from {{ as_local(start).strftime('%H:%M') }}, {{ 'in ' ~ hours ~ ' h' if hours >= 1 else 'within the hour' }}, {{ amount }}
                      {% endif %}
                    {% endif %}
                  '';
                  attributes = {
                    high = "{{ daily['weather.forecast_home'].forecast[0].temperature }}";
                    low = "{{ daily['weather.forecast_home'].forecast[0].templow }}";
                  };
                }
              ];
            }
          ];
          # no initial: an initial value would reset the dashboard edits on every restart
          input_datetime = lib.mergeAttrsList (
            map (room: {
              "heating_${room.id}_day_start" = {
                name = "${room.name} day from";
                has_date = false;
                has_time = true;
              };
              "heating_${room.id}_day_end" = {
                name = "${room.name} day until";
                has_date = false;
                has_time = true;
              };
            }) heatingRooms
          );
          input_number = lib.mergeAttrsList (
            map (
              room:
              lib.genAttrs' [ "day" "night" ] (period: {
                name = "heating_${room.id}_${period}_temperature";
                value = {
                  name = "${room.name} ${period} temperature";
                  min = 4;
                  max = 35;
                  step = 0.5;
                  unit_of_measurement = "°C";
                  mode = "box";
                };
              })
            ) heatingRooms
          );
          # room switcher of the climate dashboard on narrow screens; every climate room has a trv
          input_select.climate_room = {
            name = "Climate room";
            options = map (room: room.id) heatingRooms ++ [ "house" ];
          };
          # restart-safe timers so pausing adguard or heating never leaves them stuck off across a restart
          timer = {
            pause_adguard = {
              name = "Pause AdGuard";
              duration = "00:10:00";
              restore = true;
            };
          }
          // lib.listToAttrs (
            map (room: {
              name = "pause_heating_${room.id}";
              value = {
                name = "Pause ${room.name} heating";
                duration = "00:05:00";
                restore = true;
              };
            }) heatingRooms
          );
          # quick actions on the overview dashboard
          script = {
            leaving = {
              alias = "Leaving";
              icon = "mdi:door-open";
              sequence = [
                {
                  action = "light.turn_off";
                  target.entity_id = "all";
                }
                {
                  action = "vacuum.start";
                  target.entity_id = "vacuum.roborock_qv_35a";
                }
              ];
            };
            pause_adguard = {
              alias = "Pause AdGuard for 10 minutes";
              icon = "mdi:timer-pause-outline";
              # a second tap restarts the 10-minute timer
              mode = "restart";
              sequence = [
                {
                  action = "switch.turn_off";
                  target.entity_id = "switch.adguard_home_protection";
                }
                {
                  action = "timer.start";
                  target.entity_id = "timer.pause_adguard";
                }
              ];
            };
            pause_heating = {
              alias = "Pause heating for 5 minutes";
              icon = "mdi:window-open-variant";
              # one run per thermostat; a second tap reads the paused "off" and stops at the condition
              mode = "parallel";
              fields.thermostat = {
                description = "climate entity to pause";
                required = true;
                selector.entity.domain = "climate";
              };
              variables = {
                timer_map = lib.listToAttrs (
                  map (room: {
                    name = "climate.${room.thermostat}";
                    value = "timer.pause_heating_${room.id}";
                  }) heatingRooms
                );
                pause_timer = "{{ timer_map.get(thermostat) }}";
              };
              sequence = [
                {
                  condition = "template";
                  value_template = "{{ pause_timer is not none and states(thermostat) in ['heat', 'auto'] }}";
                }
                {
                  action = "climate.set_hvac_mode";
                  target.entity_id = "{{ thermostat }}";
                  data.hvac_mode = "off";
                }
                {
                  action = "timer.start";
                  target.entity_id = "{{ pause_timer }}";
                }
              ];
            };
          };
          automation = [
            {
              id = "pause_adguard_resume";
              alias = "adguard - resume protection after pause timer";
              description = "re-enables adguard protection when timer.pause_adguard finishes (survives restarts)";
              triggers = [
                {
                  trigger = "event";
                  event_type = "timer.finished";
                  event_data.entity_id = "timer.pause_adguard";
                }
              ];
              actions = [
                {
                  action = "switch.turn_on";
                  target.entity_id = "switch.adguard_home_protection";
                }
              ];
            }
            {
              id = "pause_heating_resume";
              alias = "heating - resume schedule after pause timer";
              description = "returns a paused thermostat to auto when its pause timer finishes, unless turned back on manually";
              mode = "parallel";
              triggers = map (room: {
                trigger = "event";
                event_type = "timer.finished";
                event_data.entity_id = "timer.pause_heating_${room.id}";
              }) heatingRooms;
              variables = {
                climate_map = lib.listToAttrs (
                  map (room: {
                    name = "timer.pause_heating_${room.id}";
                    value = "climate.${room.thermostat}";
                  }) heatingRooms
                );
                thermostat = "{{ climate_map[trigger.event.data.entity_id] }}";
              };
              conditions = [
                {
                  condition = "template";
                  value_template = "{{ is_state(thermostat, 'off') }}";
                }
              ];
              actions = [
                {
                  action = "climate.set_hvac_mode";
                  target.entity_id = "{{ thermostat }}";
                  data.hvac_mode = "auto";
                }
              ];
            }
            {
              id = "hue_dimmer_hue_button_plug";
              alias = "hue dimmer v2 - hue button toggles plug";
              description = "bottom hue button toggles smart plug";
              triggers =
                map
                  (subtype: {
                    trigger = "device";
                    domain = "mqtt";
                    device_id = "84ea6631a07c5a8cbce000de01f25349";
                    type = "action";
                    inherit subtype;
                  })
                  [
                    "recall_0"
                    "recall_1"
                  ];
              actions = [
                {
                  action = "switch.toggle";
                  target.entity_id = "switch.hue_smart_plug_philips";
                }
              ];
            }
            (
              let
                sensors = map (room: "binary_sensor.${room.id}_ventilate") rooms;
              in
              {
                id = "ventilation_notify";
                alias = "ventilation - let some fresh air in";
                description = "push to all phones when a room's ventilate sensor turns on; quiet 22:00-08:00";
                # the 08:00 trigger reports rooms that turned on during the quiet hours
                triggers =
                  map (entity_id: {
                    trigger = "state";
                    inherit entity_id;
                    to = "on";
                    for.minutes = 15;
                  }) sensors
                  ++ [
                    {
                      trigger = "time";
                      at = "08:00:00";
                    }
                  ];
                variables.rooms = "{{ ${builtins.toJSON sensors} | select('is_state', 'on') | map('state_attr', 'friendly_name') | map('replace', ' Ventilate', '') | list }}";
                conditions = [
                  {
                    condition = "time";
                    after = "08:00:00";
                    before = "22:00:00";
                  }
                  {
                    condition = "template";
                    value_template = "{{ rooms | count > 0 }}";
                  }
                  # at most one push per 3 hours when a sensor flaps around the 1 g/m³ threshold
                  {
                    condition = "template";
                    value_template = "{{ this.attributes.last_triggered is none or now() - this.attributes.last_triggered > timedelta(hours=3) }}";
                  }
                ];
                actions =
                  map
                    (action: {
                      inherit action;
                      data = {
                        title = "Let some fresh air in";
                        message = "Humid air in {{ rooms | join(', ') }}";
                      };
                    })
                    [
                      "notify.mobile_app_pixel_9"
                      "notify.mobile_app_ipad_von_anna"
                    ];
              }
            )
          ]
          ++ map (
            room:
            let
              sensor = "${room.sensor}_temperature";
              trv = room.thermostat;
              extInput = "number.${trv}_external_temperature_input";
              source = "select.${trv}_temperature_sensor_select";
              name = lib.toLower room.name;
            in
            {
              id = "trv_${room.id}_external_temperature";
              alias = "trv ${name} - feed aqara temperature";
              description = "sonoff trvzb regulates on the aqara room sensor instead of its radiator-side sensor; forces remote_temperature";
              triggers = [
                {
                  trigger = "state";
                  entity_id = sensor;
                  not_to = [
                    "unavailable"
                    "unknown"
                  ];
                }
                # the aqara only reports on change; resend when stale so the valve does not fall back to remote_source_offline
                {
                  id = "keepalive";
                  trigger = "time_pattern";
                  minutes = "/30";
                }
                # the valve resets to local_temperature after an ota update
                {
                  trigger = "state";
                  entity_id = source;
                  not_to = [
                    "remote_temperature"
                    "unavailable"
                    "unknown"
                  ];
                }
              ];
              conditions = [
                {
                  condition = "template";
                  value_template = "{{ states('${sensor}') | is_number }}";
                }
                {
                  condition = "template";
                  value_template = "{{ trigger.id != 'keepalive' or states('${source}') != 'remote_temperature' or states['${extInput}'] is none or (now() - states['${extInput}'].last_updated) > timedelta(minutes=25) }}";
                }
              ];
              actions = [
                {
                  action = "number.set_value";
                  target.entity_id = extInput;
                  # trvzb rounds external_temperature_input to 0.1 °C; match precision to avoid redundant zigbee/mqtt echoes
                  data.value = "{{ states('${sensor}') | float | round(1) }}";
                }
                {
                  "if" = [
                    {
                      condition = "template";
                      value_template = "{{ states('${source}') not in ['remote_temperature', 'unavailable', 'unknown'] }}";
                    }
                  ];
                  "then" = [
                    {
                      action = "select.select_option";
                      target.entity_id = source;
                      data.option = "remote_temperature";
                    }
                  ];
                }
              ];
            }
          ) heatingRooms
          ++ lib.concatLists (
            map (
              room:
              let
                name = lib.toLower room.name;
                climate = "climate.${room.thermostat}";
                dayStart = "input_datetime.heating_${room.id}_day_start";
                dayEnd = "input_datetime.heating_${room.id}_day_end";
                dayTemperature = "input_number.heating_${room.id}_day_temperature";
                nightTemperature = "input_number.heating_${room.id}_night_temperature";
                days = [
                  "monday"
                  "tuesday"
                  "wednesday"
                  "thursday"
                  "friday"
                  "saturday"
                  "sunday"
                ];
                # %g drops the trailing .0 that input_number states carry
                schedule = lib.concatStrings [
                  "{% set night = '%g' | format(states('${nightTemperature}') | float) %}"
                  "{% set day = '%g' | format(states('${dayTemperature}') | float) %}"
                  "00:00/{{ night }} {{ states('${dayStart}')[:5] }}/{{ day }} {{ states('${dayEnd}')[:5] }}/{{ night }}"
                ];
              in
              [
                {
                  id = "trv_${room.id}_weekly_schedule";
                  alias = "trv ${name} - weekly schedule";
                  description = "writes the schedule helpers to every day of the sonoff trvzb weekly schedule on edit";
                  mode = "restart";
                  triggers = [
                    {
                      trigger = "state";
                      entity_id = [
                        dayStart
                        dayEnd
                        dayTemperature
                        nightTemperature
                      ];
                    }
                  ];
                  conditions = [
                    {
                      condition = "template";
                      value_template = "{{ has_value('${dayStart}') and has_value('${dayEnd}') and has_value('${dayTemperature}') and has_value('${nightTemperature}') and states('${dayStart}') < states('${dayEnd}') }}";
                    }
                  ];
                  actions = [
                    {
                      action = "text.set_value";
                      target.entity_id = map (day: "text.${room.thermostat}_weekly_schedule_${day}") days;
                      data.value = schedule;
                    }
                    # the valve applies a changed schedule only at its next transition or when it enters auto
                    {
                      "if" = [
                        {
                          condition = "state";
                          entity_id = climate;
                          state = "auto";
                        }
                      ];
                      "then" = [
                        {
                          action = "climate.set_hvac_mode";
                          target.entity_id = climate;
                          data.hvac_mode = "heat";
                        }
                        { delay.seconds = 5; }
                        {
                          action = "climate.set_hvac_mode";
                          target.entity_id = climate;
                          data.hvac_mode = "auto";
                        }
                      ];
                    }
                  ];
                }
                {
                  id = "trv_${room.id}_resume_schedule";
                  alias = "trv ${name} - resume schedule";
                  description = "a manual change switches the valve to heat; return it to auto at the next schedule transition";
                  triggers = [
                    {
                      trigger = "time";
                      at = [
                        dayStart
                        dayEnd
                      ];
                    }
                  ];
                  conditions = [
                    {
                      condition = "state";
                      entity_id = climate;
                      state = "heat";
                    }
                  ];
                  actions = [
                    {
                      action = "climate.set_hvac_mode";
                      target.entity_id = climate;
                      data.hvac_mode = "auto";
                    }
                  ];
                }
              ]
            ) heatingRooms
          );
          # no http: home assistant migrates it to .storage/http once and ignores yaml
          # afterwards; trusted proxies (caddy on nixbox, the netbird proxy) live there
        };
      };

      # start after the local mqtt broker so mqtt discovery and entities come up cleanly on boot;
      # keep serial devices closed even with homeassistant_sky_connect in extraComponents (z2m owns the zbt-1)
      systemd.services.home-assistant = {
        after = lib.optional config.services.mosquitto.enable "mosquitto.service";
        wants = lib.optional config.services.mosquitto.enable "mosquitto.service";
        serviceConfig = {
          DeviceAllow = lib.mkForce [ ];
          SupplementaryGroups = lib.mkForce [ ];
        };
      };

      systemd.tmpfiles.rules = [
        "d ${configDir}/dashboards 0750 hass hass"
      ]
      ++ lib.mapAttrsToList (
        name: dashboard:
        "L+ ${configDir}/dashboards/${name}.yaml - - - - ${yaml.generate "${name}.yaml" (renderDashboard dashboard.file)}"
      ) dashboards;

      # lan clients and the srv network (router rule srv_homeassistant) reach the frontend directly;
      # ssdp (1900) and mdns/zeroconf (5353) allow lan discovery for cast, apple tv, and android tv
      networking.firewall = {
        allowedTCPPorts = [ port ];
        allowedUDPPorts = [
          1900
          5353
        ];
      };

      services.homepage-dashboard.services = [
        {
          "apps" = [
            {
              "Home Assistant" = {
                href = "https://${localHost}";
                icon = "sh-home-assistant";
                description = "smart home";
                siteMonitor = "https://${localHost}";
              };
            }
          ];
        }
      ];

      services.gatus.settings.endpoints = [
        {
          name = "home assistant";
          url = "https://${localHost}/";
          enabled = true;
          alerts = [ { type = "matrix"; } ];
          interval = "5m";
          conditions = [ "[STATUS] == 200" ];
        }
      ];
    };

  # caddy and authelia run on nixbox; the router lets the srv network reach home assistant (srv_homeassistant)
  flake.modules.nixos.homeAssistantProxy =
    { flake-self, ... }:
    let
      localHost = "ha.${flake-self.domains.local}";
      publicHost = "ha.${flake-self.domains.public}";
    in
    {
      services.caddy.virtualHosts.${localHost}.extraConfig = ''
        reverse_proxy http://${flake-self.hosts.ha-green.lan}:${toString port}
      '';

      services.authelia.instances.main.settings.identity_providers.oidc = {
        claims_policies.home_assistant.id_token = [
          "groups"
          "preferred_username"
          "name"
        ];
        clients = [
          {
            client_id = "home-assistant";
            client_name = "Home Assistant";
            public = true;
            require_pkce = true;
            pkce_challenge_method = "S256";
            token_endpoint_auth_method = "none";
            consent_mode = "implicit";
            authorization_policy = "smarthome";
            claims_policy = "home_assistant";
            redirect_uris = [
              "https://${localHost}/auth/oidc/callback"
              "https://${publicHost}/auth/oidc/callback"
            ];
            scopes = [
              "openid"
              "profile"
              "groups"
            ];
          }
        ];
      };
    };
}

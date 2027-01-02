{ rooms, ... }:
let
  tile = entity: name: icon: color: {
    type = "tile";
    inherit
      entity
      name
      icon
      color
      ;
    tap_action.action = "none";
    grid_options.columns = 6;
  };

  graphShow = {
    name = true;
    icon = false;
    state = true;
    legend = true;
    fill = false;
    labels = true;
  };

  outdoorColor = "#ffca28";

  ninaWarning =
    slot:
    let
      sensor = field: "sensor.hamburg_freie_und_hansestadt_${field}_${toString slot}";
    in
    {
      type = "conditional";
      grid_options.columns = "full";
      conditions = [
        {
          condition = "state";
          entity = "binary_sensor.nina_warning_hamburg_freie_und_hansestadt_${toString slot}";
          state = "on";
        }
      ];
      card = {
        type = "markdown";
        text_only = true;
        content = ''
          {% set severity = states('${sensor "severity"}') %}
          <ha-alert alert-type="{{ 'error' if severity in ['severe', 'extreme'] else 'warning' }}" title="{{ states('${sensor "headline"}') }}">
          {{ severity | capitalize }} · {{ states('${sensor "sender"}') }}
          </ha-alert>
        '';
      };
    };

  hero = {
    type = "custom:button-card";
    entity = "weather.forecast_home";
    show_icon = false;
    show_name = false;
    show_state = false;
    tap_action.action = "none";
    hold_action.action = "none";
    show_ripple = false;
    grid_options.columns = "full";
    custom_fields = {
      temp = ''
        [[[
          const t = parseFloat(states['sensor.openweathermap_temperature']?.state);
          return '<div class="t">' + (isNaN(t) ? '—' : t.toFixed(1) + '°') + '</div>';
        ]]]
      '';
      info = ''
        [[[
          const cond = helpers.localize(states['weather.forecast_home']);
          const feels = parseFloat(states['sensor.openweathermap_feels_like_temperature']?.state);
          const rain = states['sensor.rain_outlook'];
          const hi = rain?.attributes?.high;
          const lo = rain?.attributes?.low;
          const ah = parseFloat(states['sensor.outdoor_absolute_humidity']?.state);
          let meta = 'Feels like ' + (isNaN(feels) ? '—' : feels.toFixed(1) + '°');
          if (hi !== undefined && lo !== undefined) meta += ' · High ' + hi + '° · Low ' + lo + '°';
          if (!isNaN(ah)) meta += ' · ' + ah.toFixed(1) + ' g/m³';
          const rainText = rain ? rain.state : "";
          const dry = rainText === 'No rain in the next 12 hours';
          return '<div class="cond">' + cond + '</div><div class="meta">' + meta + '</div>'
            + (rainText ? '<div class="rain ' + (dry ? 'dry' : 'wet') + '">' + rainText + '</div>' : "");
        ]]]
      '';
    };
    styles.card = [
      { padding = "22px 26px"; }
      { cursor = "default"; }
      {
        background = "linear-gradient(120deg, rgba(122, 162, 190, 0.22), rgba(122, 162, 190, 0.03) 65%)";
      }
    ];
    extra_styles = ''
      #container {
        grid-template-areas: "temp info" !important;
        grid-template-columns: auto minmax(0, 1fr) !important;
        grid-template-rows: auto !important;
        column-gap: 28px;
        align-items: center;
        text-align: left !important;
      }
      #container > div { white-space: normal; overflow: visible; text-overflow: clip; }
      #temp .t { font-size: 60px; font-weight: 300; letter-spacing: -2px; line-height: 1; }
      #info .cond { font-size: 20px; font-weight: 500; }
      #info .meta { color: var(--secondary-text-color); font-size: 14px; margin-top: 4px; }
      #info .rain { display: inline-block; margin-top: 10px; font-size: 13px; padding: 4px 12px; border-radius: 999px; }
      #info .rain.dry { background: rgba(61, 220, 151, 0.14); color: #8beec0; }
      #info .rain.wet { background: rgba(79, 195, 247, 0.16); color: #9fdcf7; }
      @media (max-width: 600px) {
        #container {
          grid-template-areas: "temp" "info" !important;
          grid-template-columns: minmax(0, 1fr) !important;
          row-gap: 12px;
        }
        #temp .t { font-size: 48px; }
      }
    '';
  };
in
{
  views = [
    {
      type = "sections";
      title = "Weather";
      path = "weather";
      icon = "mdi:weather-cloudy";
      theme = "Frosted Glass Dark Lite";
      max_columns = 2;
      sections = [
        {
          type = "grid";
          column_span = 2;
          cards =
            map ninaWarning [
              1
              2
              3
              4
              5
            ]
            ++ [
              hero
              {
                show_current = false;
                show_forecast = true;
                type = "weather-forecast";
                entity = "weather.forecast_home";
                forecast_type = "hourly";
                forecast_slots = 12;
                grid_options.columns = "full";
              }
            ];
        }
        {
          type = "grid";
          cards = [
            {
              type = "heading";
              heading = "Conditions";
              icon = "mdi:weather-windy";
            }
            (tile "sensor.openweathermap_humidity" "Humidity" "mdi:water-percent" "blue")
            (tile "sensor.openweathermap_wind_speed" "Wind" "mdi:weather-windy" "cyan")
            (tile "sensor.openweathermap_wind_gust" "Gusts" "mdi:weather-windy-variant" "cyan")
            (tile "sensor.openweathermap_wind_bearing" "Wind Direction" "mdi:compass-outline" "cyan")
            (tile "sensor.openweathermap_pressure" "Pressure" "mdi:gauge" "grey")
            (tile "sensor.openweathermap_cloud_coverage" "Clouds" "mdi:cloud" "grey")
            (tile "sensor.openweathermap_precipitation_kind" "Precipitation" "mdi:weather-pouring" "blue")
            (tile "sensor.openweathermap_visibility" "Visibility" "mdi:eye" "grey")
          ];
        }
        {
          type = "grid";
          cards = [
            {
              type = "heading";
              heading = "Radar";
              icon = "mdi:radar";
            }
            {
              type = "custom:weather-radar-card";
              data_source = "DWD";
              past_minutes = 60;
              forecast_minutes = 120;
              forecast_refresh_minutes = 15;
              zoom_level = 8;
              height = "380px";
              disable_wheel_zoom = true;
              show_zoom = true;
              show_playback = true;
              smooth_animation = true;
              grid_options.columns = "full";
            }
          ];
        }
        {
          type = "grid";
          column_span = 2;
          cards = [
            {
              show_current = false;
              show_forecast = true;
              type = "weather-forecast";
              entity = "weather.forecast_home";
              forecast_type = "daily";
              forecast_slots = 7;
              grid_options.columns = "full";
            }
          ];
        }
        {
          type = "grid";
          cards = [
            {
              type = "heading";
              heading = "Sun";
              icon = "mdi:weather-sunny";
            }
            (tile "sensor.sun_next_dawn" "Dawn" "mdi:weather-sunset-up" "amber")
            (tile "sensor.sun_next_rising" "Sunrise" "mdi:weather-sunny" "yellow")
            (tile "sensor.sun_next_setting" "Sunset" "mdi:weather-sunset-down" "deep-orange")
            (tile "sensor.sun_next_dusk" "Dusk" "mdi:weather-night" "indigo")
          ];
        }
        {
          type = "grid";
          cards = [
            {
              type = "heading";
              heading = "48 h trends";
              icon = "mdi:chart-line";
            }
            {
              type = "custom:mini-graph-card";
              name = "Outdoor Temperature";
              grid_options.columns = "full";
              entities = [
                {
                  entity = "sensor.openweathermap_temperature";
                  name = "Temperature";
                  color = "#ef5350";
                }
                {
                  entity = "sensor.openweathermap_feels_like_temperature";
                  name = "Feels Like";
                  color = "#ffa726";
                }
              ];
              hours_to_show = 48;
              points_per_hour = 1;
              line_width = 2;
              font_size = 75;
              show = graphShow // {
                extrema = true;
              };
            }
            {
              type = "custom:mini-graph-card";
              name = "Pressure";
              grid_options.columns = "full";
              entities = [
                {
                  entity = "sensor.openweathermap_pressure";
                  color = "#90a4ae";
                }
              ];
              hours_to_show = 48;
              points_per_hour = 1;
              line_width = 2;
              font_size = 75;
              # keeps small fluctuations from looking like a storm front
              min_bound_range = 10;
              show = graphShow // {
                legend = false;
              };
            }
          ];
        }
        {
          type = "grid";
          cards = [
            {
              type = "custom:mini-graph-card";
              grid_options.columns = "full";
              entities =
                map (room: {
                  entity = "${room.sensor}_temperature";
                  inherit (room) name;
                  color = room.weatherColor;
                }) rooms
                ++ [
                  {
                    entity = "sensor.openweathermap_temperature";
                    name = "Outdoor";
                    color = outdoorColor;
                  }
                ];
              name = "Indoor vs Outdoor Temperature";
              hours_to_show = 24;
              points_per_hour = 2;
              line_width = 2;
              font_size = 75;
              animate = true;
              show = graphShow;
            }
          ];
        }
        {
          type = "grid";
          cards = [
            {
              type = "custom:mini-graph-card";
              grid_options.columns = "full";
              entities =
                map (room: {
                  entity = "${room.sensor}_humidity";
                  inherit (room) name;
                  color = room.weatherColor;
                }) rooms
                ++ [
                  {
                    entity = "sensor.openweathermap_humidity";
                    name = "Outdoor";
                    color = outdoorColor;
                  }
                ];
              name = "Indoor vs Outdoor Humidity";
              hours_to_show = 24;
              points_per_hour = 2;
              line_width = 2;
              font_size = 75;
              animate = true;
              show = graphShow;
            }
          ];
        }
      ];
    }
  ];
}

{ rooms, ... }:
let
  temperatureThresholds = import ./temperature-thresholds.nix;

  outside = {
    id = "outside";
    name = "Outside";
    icon = "mdi:tree-outline";
    sensor = "sensor.openweathermap";
  };

  batteries =
    builtins.listToAttrs (
      builtins.concatMap (
        room:
        [
          {
            name = "${room.sensor}_battery";
            value = "${room.name} sensor";
          }
        ]
        ++ (
          if room ? thermostat then
            [
              {
                name = "sensor.${room.thermostat}_battery";
                value = "${room.name} TRV";
              }
            ]
          else
            [ ]
        )
      ) rooms
    )
    // {
      "sensor.hue_dimmer_switch_philips_battery" = "Hue dimmer";
    };

  ninaSlots = builtins.genList (n: toString (n + 1)) 5;

  vacuum = "vacuum.roborock_qv_35a";
  adaptiveSwitch = "switch.living_room_adaptive_lighting_adaptive_light";

  mediaPlayers = [
    "media_player.shield"
    "media_player.lg_tv"
    "media_player.android_airplay_android_airplay"
  ];

  energySensors = [
    "sensor.tasmota_server_energy"
    "sensor.tasmota_wan_energy"
    "sensor.tasmota_tv_energy"
  ];

  amber = "#ffb547";
  blue = "#4fc3f7";
  green = "#3ddc97";
  red = "#ef5350";

  calendars = {
    "calendar.family" = "#b39ddb";
    "calendar.waste_collection_schedule_stadtreinigung_hamburg" = green;
  };

  desktopOnly = [
    {
      condition = "screen";
      media_query = "(min-width: 768px)";
    }
  ];

  mobileOnly = [
    {
      condition = "screen";
      media_query = "(max-width: 767px)";
    }
  ];

  concat = builtins.concatStringsSep;
  jsList = xs: "[" + concat ", " (map (x: "'${x}'") xs) + "]";
  # button-card styles take a list of single-property maps
  css = attrs: map (name: { ${name} = attrs.${name}; }) (builtins.attrNames attrs);

  navigate = path: {
    action = "navigate";
    navigation_path = path;
  };

  perform = action: target: data: {
    action = "perform-action";
    perform_action = action;
    inherit target data;
  };

  adaptiveReset = perform "script.turn_on" { entity_id = "script.adaptive_lighting_reset"; } { };

  frameless = ''
    --ha-card-background: transparent;
    --card-background-color: transparent;
    --ha-card-box-shadow: none;
    --ha-card-border-width: 0px;
    --ha-card-border-color: transparent;
  '';

  fieldReset = ''
    #container > div { white-space: normal; overflow: visible; text-overflow: clip; }
  '';

  container = layout: cards: {
    type = "custom:button-card";
    show_icon = false;
    show_name = false;
    tap_action.action = "none";
    hold_action.action = "none";
    show_ripple = false;
    grid_options.columns = "full";
    styles.card = css {
      background = "none";
      border = "none";
      box-shadow = "none";
      padding = "0";
      overflow = "visible";
      cursor = "default";
    };
    extra_styles = ''
      #container { ${layout} }
      #container > div { grid-area: auto !important; min-width: 0; }
      /* button-card only sets the hidden attribute, which its own display: block overrides */
      #container > div:has(> button-card[hidden]) { display: none !important; }
    '';
    # numbered keys keep the cards in list order
    custom_fields = builtins.listToAttrs (
      builtins.genList (i: {
        name = "c${toString (10 + i)}";
        value.card = builtins.elemAt cards i;
      }) (builtins.length cards)
    );
  };

  pill =
    {
      name,
      icon,
      color,
      label ? null,
      action,
      height ? "64px",
      extra ? { },
    }:
    {
      type = "custom:button-card";
      inherit name icon;
      show_label = label != null;
      tap_action = action;
      hold_action.action = "none";
      styles = {
        card = css {
          padding = "0 14px";
          inherit height;
        };
        grid = css (
          {
            grid-template-columns = "40px 1fr";
            column-gap = "12px";
            text-align = "left";
          }
          // (
            if label != null then
              {
                grid-template-areas = ''"i n" "i l"'';
                grid-template-rows = "auto auto";
              }
            else
              {
                grid-template-areas = ''"i n"'';
                grid-template-rows = "auto";
              }
          )
        );
        img_cell = css {
          width = "40px";
          height = "40px";
          border-radius = "12px";
          background = "rgba(255, 255, 255, 0.07)";
        };
        icon = css {
          width = "22px";
          inherit color;
        };
        name = css {
          justify-self = "start";
          align-self = if label != null then "end" else "center";
          font-size = "15px";
          font-weight = "500";
        };
        label = css {
          justify-self = "start";
          align-self = "start";
          font-size = "12px";
          color = "var(--secondary-text-color)";
        };
      };
    }
    // (if label != null then { inherit label; } else { })
    // extra;

  alPausedExpr = "((states['${adaptiveSwitch}']?.attributes?.manual_control || []).length > 0)";
  alActiveExpr = "(states['${adaptiveSwitch}']?.state === 'on' && !${alPausedExpr})";
  alKelvinExpr = "Math.round(states['${adaptiveSwitch}']?.attributes?.color_temp_kelvin || 0)";

  heroText = ''
    [[[
      const st = (e) => states[e] ? states[e].state : undefined;
      const h = new Date().getHours();
      const greet = h < 11 ? 'Good morning' : h < 18 ? 'Good afternoon' : 'Good evening';
      // exclude group entity to avoid double-counting living room bulbs
      const lit = Object.keys(states).filter((e) => e.startsWith('light.') && e !== 'light.living_room_bulbs' && st(e) === 'on').length;
      const temps = ${
        jsList (map (room: "${room.sensor}_temperature") rooms)
      }.map((e) => parseFloat(st(e))).filter((x) => !isNaN(x));
      const inside = temps.length ? (temps.reduce((a, b) => a + b, 0) / temps.length).toFixed(1) : '?';
      const out = parseFloat(st('sensor.openweathermap_temperature'));
      const cond = helpers.localize(states['weather.forecast_home']).toLowerCase();
      const alK = ${alKelvinExpr};
      const alTag = lit && ${alActiveExpr} && alK ? ' (Adaptive ' + alK + 'K)' : "";
      let s = greet + ', ' + user.name + '. ';
      s += lit ? '<b>' + lit + (lit === 1 ? ' light' : ' lights') + '</b> on' + alTag + ', ' : 'All lights off, ';
      s += '<b>' + inside + '°</b> inside, ' + (isNaN(out) ? '?' : out.toFixed(1)) + '° and ' + cond + ' outside.';
      if (st('${vacuum}') === 'cleaning') s += ' The Roborock is cleaning.';
      return s;
    ]]]
  '';

  hero = {
    type = "custom:button-card";
    show_icon = false;
    show_name = false;
    tap_action.action = "none";
    hold_action.action = "none";
    show_ripple = false;
    # the clock has no entity to follow, so the card redraws on a timer
    update_timer = 10000;
    grid_options.columns = "full";
    custom_fields = {
      clock = ''
        [[[
          const d = new Date();
          return '<div class="t">' + helpers.formatTime24h(d) + '</div><div class="d">' + helpers.formatDateWeekdayDay(d) + '</div>';
        ]]]
      '';
      text = heroText;
      wx.card = {
        type = "weather-forecast";
        entity = "weather.forecast_home";
        show_current = false;
        show_forecast = true;
        forecast_type = "daily";
        forecast_slots = 5;
      };
    };
    styles.card = css {
      padding = "24px 28px";
      cursor = "default";
      background = "linear-gradient(120deg, rgba(122, 162, 190, 0.22), rgba(122, 162, 190, 0.03) 65%)";
    };
    extra_styles = fieldReset + ''
      #container {
        grid-template-areas: "clock text wx" !important;
        grid-template-columns: auto minmax(0, 1fr) minmax(0, 360px) !important;
        grid-template-rows: auto !important;
        column-gap: 32px;
        row-gap: 18px;
        text-align: left !important;
      }
      #clock .t { font-size: 60px; font-weight: 300; letter-spacing: -2px; line-height: 1; }
      #clock .d { color: var(--secondary-text-color); margin-top: 8px; font-size: 14px; }
      #text { font-size: 18px; font-weight: 300; line-height: 1.5; }
      #text b { font-weight: 500; }
      #wx { ${frameless} }
    '';
  };

  chip =
    {
      name,
      icon,
      color,
      hidden,
      action,
    }:
    {
      type = "custom:button-card";
      inherit
        name
        icon
        hidden
        ;
      tap_action = action;
      hold_action.action = "none";
      styles = {
        card = css {
          padding = "8px 16px 8px 10px";
          border-radius = "999px";
          background = "color-mix(in srgb, ${color} 12%, transparent)";
          border = "1px solid color-mix(in srgb, ${color} 45%, transparent)";
          box-shadow = "none";
          width = "auto";
        };
        grid = css {
          grid-template-areas = ''"i n"'';
          grid-template-columns = "22px auto";
          column-gap = "8px";
        };
        icon = css {
          width = "20px";
          inherit color;
        };
        name = css {
          font-size = "14px";
          color = "color-mix(in srgb, ${color} 55%, white)";
        };
      };
    };

  ventilateEntities = map (room: "binary_sensor.${room.id}_ventilate") rooms;
  ninaEntities = map (
    slot: "binary_sensor.nina_warning_hamburg_freie_und_hansestadt_${slot}"
  ) ninaSlots;
  roomNames = "{${
    concat ", " (map (room: "'binary_sensor.${room.id}_ventilate': '${room.name}'") rooms)
  }}";
  batteryNames = "{${
    concat ", " (builtins.attrValues (builtins.mapAttrs (e: n: "'${e}': '${n}'") batteries))
  }}";
  lowBatteries = "Object.entries(${batteryNames}).filter(([e]) => states[e] && parseFloat(states[e].state) < 20)";
  ventilating = "${jsList ventilateEntities}.filter((e) => states[e] && states[e].state === 'on')";
  warnings = "${jsList ninaEntities}.filter((e) => states[e] && states[e].state === 'on')";
  litLights = "Object.keys(states).filter((e) => e.startsWith('light.') && e !== 'light.living_room_bulbs' && states[e].state === 'on')";

  chips =
    container "display: flex !important; flex-wrap: wrap; gap: 10px;" [
      (chip {
        name = "[[[ return 'Let some fresh air in: ' + ${ventilating}.map((e) => (${roomNames})[e]).join(', '); ]]]";
        icon = "mdi:window-open-variant";
        color = blue;
        hidden = "[[[ return ${ventilating}.length === 0; ]]]";
        action = navigate "/dashboard-climate";
      })
      (chip {
        name = "[[[ const l = ${lowBatteries}; return (l.length === 1 ? 'Low battery: ' : l.length + ' low batteries: ') + l.map(([, n]) => n).join(', '); ]]]";
        icon = "mdi:battery-alert-variant-outline";
        color = amber;
        hidden = "[[[ return ${lowBatteries}.length === 0; ]]]";
        action = navigate "/config/devices/dashboard";
      })
      (chip {
        name = "[[[ const n = ${litLights}.length; return n + (n === 1 ? ' light' : ' lights') + ' on · tap to turn off'; ]]]";
        icon = "mdi:lightbulb-group-outline";
        color = amber;
        hidden = "[[[ return ${litLights}.length === 0; ]]]";
        action = perform "light.turn_off" { entity_id = "all"; } { };
      })
      (chip {
        name = "[[[ const k = ${alKelvinExpr}; return ${alPausedExpr} ? 'Adaptive Lighting paused · tap to resume' : 'Adaptive Lighting · ' + k + ' K'; ]]]";
        icon = "mdi:theme-light-dark";
        color = green;
        hidden = "[[[ return !states['${adaptiveSwitch}'] || states['${adaptiveSwitch}'].state !== 'on'; ]]]";
        action = adaptiveReset;
      })
      (chip {
        name = "[[[ return ${warnings}.map((e) => states[e.replace('binary_sensor.nina_warning_', 'sensor.').replace(/_(\\d)$/, '_headline_$1')]?.state).filter(Boolean).join(' · '); ]]]";
        icon = "mdi:alert-outline";
        color = red;
        hidden = "[[[ return ${warnings}.length === 0; ]]]";
        action = navigate "/dashboard-weather";
      })
    ]
    # the chips read entities the card cannot track, so it redraws on a timer
    // {
      update_timer = 5000;
    };

  chipsVisibility = desktopOnly ++ [
    {
      condition = "or";
      conditions =
        map (entity: {
          condition = "state";
          inherit entity;
          state = "on";
        }) (ventilateEntities ++ ninaEntities ++ [ adaptiveSwitch ])
        ++ map (entity: {
          condition = "numeric_state";
          inherit entity;
          below = 20;
        }) (builtins.attrNames batteries)
        ++
          map
            (entity: {
              condition = "state";
              inherit entity;
              state = "on";
            })
            [
              "light.living_room_bulbs"
              "light.hue_white_ambiance_philips_1"
              "light.hue_white_ambiance_philips_2"
            ];
    }
  ];

  quick =
    container
      "display: grid !important; grid-template-columns: repeat(auto-fit, minmax(170px, 1fr)) !important; grid-template-areas: none !important; grid-template-rows: auto !important; gap: 12px;"
      [
        (pill {
          name = "Adaptive";
          label = "[[[ const k = ${alKelvinExpr}; return ${alActiveExpr} && k ? 'auto · ' + k + ' K' : (${alPausedExpr} ? 'paused · resume' : 'color temp'); ]]]";
          icon = "mdi:theme-light-dark";
          color = amber;
          action = adaptiveReset;
          extra = {
            entity = adaptiveSwitch;
            styles.card = css {
              padding = "0 14px";
              height = "64px";
              border-color = "[[[ return ${alActiveExpr} ? 'rgba(255, 181, 71, 0.45)' : ''; ]]]";
              background = "[[[ return ${alActiveExpr} ? 'rgba(255, 181, 71, 0.09)' : ''; ]]]";
            };
          };
        })
        (pill {
          name = "Evening";
          label = "warm light, 40 %";
          icon = "mdi:weather-sunset";
          color = amber;
          action = perform "light.turn_on" { area_id = "living_room"; } {
            brightness_pct = 40;
            color_temp_kelvin = 2700;
          };
        })
        (pill {
          name = "Movie";
          label = "dim, 10 %";
          icon = "mdi:movie-open-outline";
          color = "#b39ddb";
          action = perform "light.turn_on" { area_id = "living_room"; } {
            brightness_pct = 10;
            color_temp_kelvin = 2200;
          };
        })
        (pill {
          name = "Leaving";
          label = "all off + vacuum";
          icon = "mdi:door-open";
          color = blue;
          action = perform "script.turn_on" { entity_id = "script.leaving"; } { } // {
            confirmation.text = "Turn off all lights and start the Roborock?";
          };
        })
        (pill {
          name = "Ask Assist";
          label = "llama_cpp";
          icon = "mdi:microphone-outline";
          color = green;
          action.action = "assist";
        })
      ];

  hasControls = room: room ? light || room ? thermostat;

  roomButtons =
    room:
    container "display: flex !important; flex-wrap: wrap; gap: 8px;" (
      (
        if room ? light then
          [
            (smallButton
              "[[[ const l = states['${room.light}']; if (!l || l.state !== 'on') return 'Lights off'; const k = l.attributes.color_temp_kelvin; return k ? 'On · ' + Math.round(k) + ' K' : 'Lights on'; ]]]"
              "mdi:lightbulb-outline"
              (perform "light.toggle" { entity_id = room.light; } { })
            )
          ]
        else
          [ ]
      )
      ++ (
        if room ? thermostat then
          [
            (smallButton
              "[[[ const c = states['climate.${room.thermostat}']; if (!c) return 'Heating'; return c.state === 'off' ? 'Heating off' : (c.attributes.hvac_action === 'heating' ? 'Heating to ' : 'Target ') + c.attributes.temperature + '°'; ]]]"
              "mdi:radiator"
              {
                action = "more-info";
                entity = "climate.${room.thermostat}";
              }
            )
          ]
        else
          [ ]
      )
    );

  roomPopup = room: {
    type = "custom:bubble-card";
    card_type = "pop-up";
    hash = "#${room.id}";
    inherit (room) name icon;
    width_desktop = "760px";
    bg_opacity = "55";
    bg_blur = "24";
    backdrop_blur = "6";
    cards =
      (
        if room ? light then
          [
            {
              type = "tile";
              entity = room.light;
              name = "Lights";
              grid_options.columns = "full";
              features_position = "bottom";
              features = [
                { type = "light-brightness"; }
                { type = "light-color-temp"; }
              ];
            }
            {
              type = "tile";
              entity = adaptiveSwitch;
              name = "Adaptive Lighting (color temp)";
              icon = "mdi:theme-light-dark";
              grid_options.columns = 6;
            }
            {
              type = "tile";
              entity = "script.adaptive_lighting_reset";
              name = "Resume auto kelvin";
              icon = "mdi:refresh";
              hide_state = true;
              tap_action = adaptiveReset;
              icon_tap_action = adaptiveReset;
              grid_options.columns = 6;
            }
          ]
        else
          [ ]
      )
      ++ (
        if room ? thermostat then
          [
            {
              type = "tile";
              entity = "climate.${room.thermostat}";
              name = "Heating";
              grid_options.columns = "full";
              features_position = "bottom";
              features = [
                { type = "target-temperature"; }
                {
                  type = "climate-hvac-modes";
                  hvac_modes = [
                    "heat"
                    "auto"
                    "off"
                  ];
                }
              ];
            }
            (
              let
                pause = perform "script.turn_on" { entity_id = "script.pause_heating"; } {
                  variables.thermostat = "climate.${room.thermostat}";
                };
              in
              {
                type = "tile";
                entity = "script.pause_heating";
                name = "Pause heating 5 min";
                hide_state = true;
                tap_action = pause;
                icon_tap_action = pause;
              }
            )
          ]
        else
          [ ]
      )
      ++ [
        {
          type = "custom:bubble-card";
          card_type = "button";
          button_type = "name";
          name = "Climate dashboard";
          icon = "mdi:home-thermometer";
          tap_action = navigate "/dashboard-climate";
        }
      ];
  };

  roomCard =
    room:
    let
      lit = room ? light;
      temperature = "${room.sensor}_temperature";
      humidity = "${room.sensor}_humidity";
      isOn = "states['${room.light}'] && states['${room.light}'].state === 'on'";
    in
    {
      type = "custom:button-card";
      entity = if lit then room.light else temperature;
      inherit (room) name icon;
      tap_action = if hasControls room then navigate "#${room.id}" else navigate "/dashboard-climate";
      hold_action = {
        action = "more-info";
        entity = temperature;
      };
      grid_options.columns = 12;
      custom_fields = {
        tag =
          if room.id == "outside" then
            ''
              [[[
                const ah = parseFloat(states['sensor.outdoor_absolute_humidity']?.state);
                return isNaN(ah) ? "" : '<span class="dry">' + ah.toFixed(1) + ' g/m³</span>';
              ]]]
            ''
          else
            ''
              [[[
                const vent = states['binary_sensor.${room.id}_ventilate']?.state === 'on';
                const h = parseFloat(states['${humidity}']?.state);
                if (!vent) return "";
                const cls = !isNaN(h) && h >= 65 ? 'bad' : !isNaN(h) && h >= 58 ? 'warn' : "";
                return '<span class="' + cls + '">air out</span>';
              ]]]
            '';
        temp =
          if room.id == "outside" then
            ''
              [[[
                const t = parseFloat(states['${temperature}']?.state);
                const h = parseFloat(states['${humidity}']?.state);
                const feels = parseFloat(states['sensor.openweathermap_feels_like_temperature']?.state);
                return '<span class="v">' + (isNaN(t) ? '—' : t.toFixed(1) + '°') + '</span>'
                  + '<span class="h">' + (isNaN(h) ? "" : Math.round(h) + ' %') + '</span>'
                  + (isNaN(feels) ? "" : '<span class="m">feels ' + feels.toFixed(1) + '°</span>');
              ]]]
            ''
          else
            ''
              [[[
                const t = parseFloat(states['${temperature}']?.state);
                const h = parseFloat(states['${humidity}']?.state);
                const ah = parseFloat(states['sensor.${room.id}_absolute_humidity']?.state);
                const mw = parseFloat(states['sensor.${room.id}_mold_wall_temperature']?.state);
                const hCls = !isNaN(h) && h >= 65 ? 'bad' : !isNaN(h) && h >= 58 ? 'warn' : "";
                const meta = (!isNaN(ah) ? ah.toFixed(1) + ' g/m³' : "")
                  + (!isNaN(mw) ? ' · mold &lt;' + mw.toFixed(1) + '°' : "");
                return '<span class="v">' + (isNaN(t) ? '—' : t.toFixed(1) + '°') + '</span>'
                  + '<span class="h ' + hCls + '">' + (isNaN(h) ? "" : Math.round(h) + ' %') + '</span>'
                  + (meta ? '<span class="m">' + meta + '</span>' : "");
              ]]]
            '';
        sub =
          if hasControls room then
            { card = roomButtons room; }
          else if room.id == "outside" then
            "[[[ return helpers.localize(states['weather.forecast_home']); ]]]"
          else
            "no lights";
        graph.card = {
          type = "custom:mini-graph-card";
          entities = [ temperature ];
          hours_to_show = 24;
          points_per_hour = 2;
          height = 70;
          line_width = 3;
          animate = true;
          color_thresholds = temperatureThresholds;
          color_thresholds_transition = "hard";
          tap_action.action = "none";
          show = {
            name = false;
            icon = false;
            state = false;
            legend = false;
            labels = false;
            extrema = false;
            fill = "fade";
          };
        };
      };
      styles = {
        card = css (
          {
            padding = "18px 18px 0";
            height = "100%";
          }
          // (
            if lit then
              {
                background = "[[[ return ${isOn} ? 'radial-gradient(280px 170px at 85% 0%, rgba(255, 181, 71, 0.28), transparent 70%)' : 'none'; ]]]";
                border-color = "[[[ return ${isOn} ? 'rgba(255, 181, 71, 0.5)' : ''; ]]]";
              }
            else
              { }
          )
        );
        grid = css {
          grid-template-areas = ''"i n tag" "temp temp temp" "sub sub sub" "graph graph graph"'';
          grid-template-columns = "40px 1fr auto";
          grid-template-rows = "40px auto auto auto";
          column-gap = "12px";
          text-align = "left";
        };
        img_cell = css (
          {
            width = "40px";
            height = "40px";
            border-radius = "50%";
            background = "rgba(255, 255, 255, 0.08)";
            transition = "all 0.3s";
          }
          // (
            if lit then
              {
                background = "[[[ return ${isOn} ? '${amber}' : 'rgba(255, 255, 255, 0.08)'; ]]]";
                box-shadow = "[[[ return ${isOn} ? '0 0 22px rgba(255, 181, 71, 0.55)' : 'none'; ]]]";
              }
            else
              { }
          )
        );
        icon = css {
          width = "22px";
          color =
            if lit then
              "[[[ return ${isOn} ? '#2a1a00' : 'var(--primary-text-color)'; ]]]"
            else
              "var(--primary-text-color)";
        };
        name = css {
          justify-self = "start";
          font-size = "16px";
          font-weight = "500";
        };
      };
      extra_styles = fieldReset + ''
        #tag span { font-size: 12px; padding: 4px 10px; border-radius: 999px; background: rgba(79, 195, 247, 0.16); color: #9fdcf7; }
        #tag span.warn { background: rgba(255, 181, 71, 0.16); color: #ffd188; }
        #tag span.bad { background: rgba(239, 83, 80, 0.18); color: #ff9c9a; }
        #tag span.dry { background: rgba(61, 220, 151, 0.16); color: #8beec0; }
        #temp { margin-top: 14px; display: flex; align-items: baseline; flex-wrap: wrap; gap: 8px; }
        #temp .v { font-size: 30px; font-weight: 300; }
        #temp .h { font-size: 14px; color: var(--secondary-text-color); }
        #temp .h.warn { color: ${amber}; font-weight: 500; }
        #temp .h.bad { color: ${red}; font-weight: 500; }
        #temp .m { font-size: 12px; color: var(--secondary-text-color); opacity: 0.85; }
        #sub { color: var(--secondary-text-color); font-size: 13px; margin-top: 4px; }
        #graph { margin: 4px -18px 0; ${frameless} }
      '';
    };

  sideHead = icon: title: status: ''
    [[[ return '<div class="head"><ha-icon icon="${icon}"></ha-icon><span>${title}</span><span class="r">' + (${status}) + '</span></div>'; ]]]
  '';

  sideStyles = ''
    #container { grid-template-areas: "head" "body" "foot" !important; grid-template-columns: minmax(0, 1fr) !important; grid-template-rows: auto !important; text-align: left !important; justify-items: stretch; row-gap: 8px; }
    .head { display: flex; align-items: center; gap: 8px; color: var(--secondary-text-color); font-size: 13px; }
    .head ha-icon { margin: 0; width: 18px; height: 18px; }
    .head .r { margin-left: auto; font-size: 12px; }
    .big { font-size: 28px; font-weight: 300; }
    .big small { font-size: 14px; color: var(--secondary-text-color); margin-left: 4px; }
    #body { font-size: 14px; }
    #foot { display: flex; gap: 8px; }
  '';

  sideCard =
    attrs:
    {
      type = "custom:button-card";
      show_icon = false;
      show_name = false;
      hold_action.action = "none";
      grid_options.columns = "full";
      styles.card = css { padding = "16px 18px"; };
      extra_styles = fieldReset + sideStyles + (attrs.extraStyles or "");
    }
    // removeAttrs attrs [ "extraStyles" ];

  smallButton = name: icon: action: {
    type = "custom:button-card";
    inherit name icon;
    tap_action = action;
    hold_action.action = "none";
    styles = {
      card = css {
        padding = "6px 14px 6px 10px";
        border-radius = "999px";
        width = "auto";
      };
      grid = css {
        grid-template-areas = ''"i n"'';
        grid-template-columns = "20px auto";
        column-gap = "6px";
      };
      icon = css { width = "18px"; };
      name = css { font-size = "13px"; };
    };
  };

  sum =
    sensors:
    "${jsList sensors}.map((e) => parseFloat(states[e] && states[e].state)).filter((x) => !isNaN(x)).reduce((a, b) => a + b, 0)";

  energy = sideCard {
    # redraw on a timer: the hourly statistics arrive after the first draw
    update_timer = 15000;
    tap_action = navigate "/energy";
    custom_fields = {
      head =
        sideHead "mdi:flash" "Energy today"
          "'yesterday ' + ${sum (map (s: "${s}_yesterday") energySensors)}.toFixed(1) + ' kWh'";
      body = "[[[ return '<div class=\"big\">' + ${
        sum (map (s: "${s}_today") energySensors)
      }.toFixed(2) + '<small>kWh</small></div>'; ]]]";
      foot = ''
        [[[
          const ids = ${jsList (map (s: "${s}_total") energySensors)};
          const c = window.overviewEnergy || (window.overviewEnergy = { t: 0, data: null });
          if (Date.now() - c.t > 300000) {
            c.t = Date.now();
            const start = new Date();
            start.setHours(0, 0, 0, 0);
            hass.callWS({ type: 'recorder/statistics_during_period', start_time: start.toISOString(), statistic_ids: ids, period: 'hour', types: ['change'] }).then((r) => { c.data = r; });
          }
          const hours = new Array(24).fill(0);
          if (c.data) for (const id of ids) for (const p of (c.data[id] || [])) hours[new Date(p.start).getHours()] += p.change || 0;
          const max = Math.max(...hours, 0.01);
          const now = new Date().getHours();
          let bars = "";
          hours.forEach((v, i) => {
            const height = Math.max(2, v / max * 50);
            bars += '<rect x="' + (i * 10 + 1) + '" y="' + (54 - height) + '" width="8" height="' + height + '" rx="2" fill="' + (i <= now ? '${amber}' : 'rgba(255, 255, 255, 0.1)') + '"/>';
          });
          return '<svg viewBox="0 0 240 54" preserveAspectRatio="none" style="width: 100%; height: 54px; display: block">' + bars + '</svg>';
        ]]]
      '';
    };
    extraStyles = ''
      .head ha-icon { color: ${amber}; }
      #foot { display: block; }
    '';
  };

  agendaCache = "(window.overviewAgenda || (window.overviewAgenda = { t: 0, day: '', events: null, error: null }))";

  agenda = sideCard {
    # redraw on a timer: the events arrive after the first draw, so poll fast until they are cached
    update_timer = "[[[ const c = ${agendaCache}; return c.events || c.error ? 15000 : 500; ]]]";
    tap_action = navigate "/calendar";
    custom_fields = {
      head =
        sideHead "mdi:calendar-today" "Today"
          "${agendaCache}.events ? ${agendaCache}.events.length + (${agendaCache}.events.length === 1 ? ' event' : ' events') : ''";
      body = ''
        [[[
          const colors = ${builtins.toJSON calendars};
          const c = ${agendaCache};
          const start = new Date();
          start.setHours(0, 0, 0, 0);
          const end = new Date(start);
          end.setDate(end.getDate() + 1);
          if (Date.now() - c.t > 300000 || c.day !== start.toDateString()) {
            c.t = Date.now();
            c.day = start.toDateString();
            const q = '?start=' + encodeURIComponent(start.toISOString()) + '&end=' + encodeURIComponent(end.toISOString());
            Promise.all(Object.keys(colors).filter((e) => states[e]).map((e) => hass.callApi('GET', 'calendars/' + e + q).then((r) => r.map((ev) => Object.assign(ev, { cal: e })))))
              .then((l) => { c.events = l.flat().sort((a, b) => (a.start.date ? 0 : 1) - (b.start.date ? 0 : 1) || new Date(a.start.dateTime || a.start.date) - new Date(b.start.dateTime || b.start.date)); c.error = null; })
              .catch((err) => { c.error = (err.body && err.body.message) || err.error || err.message || String(err); });
          }
          const esc = (s) => String(s).replace(/&/g, '&amp;').replace(/</g, '&lt;');
          if (c.error) return '<div class="none">' + esc(c.error) + '</div>';
          if (!c.events) return '<div class="none">Loading…</div>';
          if (!c.events.length) return '<div class="none">Nothing today</div>';
          const now = new Date();
          return c.events.map((ev) => {
            const allDay = !!ev.start.date;
            const past = !allDay && new Date(ev.end.dateTime) < now;
            const time = allDay ? 'all day' : helpers.formatTime24h(new Date(ev.start.dateTime));
            return '<div class="ev' + (past ? ' past' : "") + '"><i style="background: ' + colors[ev.cal] + '"></i><span class="tm">' + time + '</span><span class="sm">' + esc(ev.summary) + '</span></div>';
          }).join("");
        ]]]
      '';
    };
    extraStyles = ''
      .head ha-icon { color: ${blue}; }
      .ev { display: flex; align-items: center; gap: 10px; padding: 3px 0; }
      .ev i { flex: none; width: 8px; height: 8px; border-radius: 50%; }
      .ev .tm { flex: none; width: 52px; color: var(--secondary-text-color); font-size: 13px; }
      .ev .sm { overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
      .ev.past { opacity: 0.45; }
      .none { color: var(--secondary-text-color); }
    '';
  };

  roborock = sideCard {
    entity = vacuum;
    tap_action = navigate "/dashboard-roboclean";
    custom_fields = {
      head =
        sideHead "mdi:robot-vacuum" "Roborock"
          "helpers.localize(entity) + ' · ' + Math.round(parseFloat(states['sensor.roborock_qv_35a_battery']?.state)) + ' %'";
      body = ''
        [[[
          const area = parseFloat(states['sensor.roborock_qv_35a_cleaning_area']?.state);
          const secs = parseFloat(states['sensor.roborock_qv_35a_cleaning_time']?.state);
          if (isNaN(area) || isNaN(secs)) return 'No run yet';
          return 'Last run: ' + area.toFixed(1) + ' m² in ' + Math.round(secs / 60) + ' min';
        ]]]
      '';
      foot.card = container "display: flex !important; gap: 8px;" [
        (smallButton "Clean" "mdi:play" (perform "vacuum.start" { entity_id = vacuum; } { }))
        (smallButton "Dock" "mdi:home-import-outline" (
          perform "vacuum.return_to_base" { entity_id = vacuum; } { }
        ))
      ];
    };
  };

  adguard = sideCard {
    entity = "switch.adguard_home_protection";
    tap_action = navigate "/internet-security";
    custom_fields = {
      head =
        sideHead "mdi:shield-check-outline" "AdGuard"
          "entity.state === 'on' ? Math.round(parseFloat(states['sensor.adguard_home_dns_queries_blocked_ratio']?.state) * 10) / 10 + ' % blocked' : 'paused'";
      body = ''
        [[[
          const q = parseInt(states['sensor.adguard_home_dns_queries']?.state, 10);
          const b = parseInt(states['sensor.adguard_home_dns_queries_blocked']?.state, 10);
          const ms = parseFloat(states['sensor.adguard_home_average_processing_speed']?.state);
          const parts = [];
          if (!isNaN(q)) parts.push(q.toLocaleString() + ' queries');
          if (!isNaN(b)) parts.push(b.toLocaleString() + ' blocked');
          if (!isNaN(ms)) parts.push(Math.round(ms) + ' ms');
          return parts.join(' · ') || 'No DNS stats';
        ]]]
      '';
      foot.card = container "display: flex !important; gap: 8px;" [
        (smallButton "Pause 10 min" "mdi:timer-pause-outline" (
          perform "script.turn_on" { entity_id = "script.pause_adguard"; } { }
        ))
      ];
    };
    extraStyles = ''
      .head ha-icon { color: ${green}; }
      #body { color: var(--secondary-text-color); font-size: 13px; }
    '';
  };

  # ============================================================
  # MOBILE BENTO (Direction B, shown on max-width: 767px)
  # ============================================================

  bentoCardCss = {
    background = "#14171f";
    border = "1px solid #222736";
    border-radius = "18px";
    box-shadow = "none";
    padding = "14px";
  };

  mobileTopbar = {
    type = "custom:button-card";
    show_icon = false;
    show_name = false;
    tap_action = navigate "/dashboard-weather";
    hold_action.action = "none";
    update_timer = 10000;
    grid_options.columns = "full";
    custom_fields = {
      left = ''
        [[[
          const d = new Date();
          const out = parseFloat(states['sensor.openweathermap_temperature']?.state);
          const cond = helpers.localize(states['weather.forecast_home']);
          return '<div class="tm">' + helpers.formatTime24h(d) + '</div>'
            + '<div class="dt">' + helpers.formatDateWeekdayDay(d) + ' · ' + (isNaN(out) ? '?' : out.toFixed(1) + '°') + ' ' + cond + '</div>';
        ]]]
      '';
      badges = ''
        [[[
          const v = ${ventilating}.length;
          const lit = ${litLights}.length;
          const alK = ${alKelvinExpr};
          const ag = states['switch.adguard_home_protection']?.state === 'on';
          let html = "";
          if (v) html += '<span class="b blue">Air out (' + v + ')</span>';
          if (lit) html += '<span class="b amber">' + lit + ' on' + (${alActiveExpr} && alK ? ' · ' + alK + 'K' : "") + '</span>';
          html += '<span class="b ' + (ag ? 'green' : 'red') + '">' + (ag ? 'AdGuard' : 'AG paused') + '</span>';
          return html;
        ]]]
      '';
    };
    styles.card = css (bentoCardCss // { padding = "14px 16px"; });
    extra_styles = fieldReset + ''
      #container {
        grid-template-areas: "left" "badges" !important;
        grid-template-columns: minmax(0, 1fr) !important;
        row-gap: 10px;
        text-align: left !important;
      }
      #left { display: flex; align-items: baseline; justify-content: space-between; gap: 10px; flex-wrap: wrap; }
      #left .tm { font-size: 26px; font-weight: 600; letter-spacing: -0.5px; line-height: 1; }
      #left .dt { font-size: 12px; color: var(--secondary-text-color); }
      #badges { display: flex; flex-wrap: wrap; gap: 6px; }
      #badges .b { font-size: 11px; font-weight: 500; padding: 3px 9px; border-radius: 999px; }
      #badges .blue { background: rgba(79, 195, 247, 0.16); color: #9fdcf7; }
      #badges .amber { background: rgba(255, 181, 71, 0.16); color: #ffd188; }
      #badges .green { background: rgba(61, 220, 151, 0.16); color: #8beec0; }
      #badges .red { background: rgba(239, 83, 80, 0.18); color: #ff9c9a; }
    '';
  };

  mobileSceneBtn = name: icon: action: extraCardCss: {
    type = "custom:button-card";
    inherit name icon;
    tap_action = action;
    hold_action.action = "none";
    styles = {
      card = css (
        {
          background = "#14171f";
          border = "1px solid #222736";
          border-radius = "12px";
          box-shadow = "none";
          padding = "9px 12px";
          width = "auto";
        }
        // extraCardCss
      );
      grid = css {
        grid-template-areas = ''"i n"'';
        grid-template-columns = "18px auto";
        column-gap = "6px";
      };
      icon = css { width = "16px"; };
      name = css {
        font-size = "12.5px";
        font-weight = "500";
      };
    };
  };

  mobileScenes = container "display: flex !important; flex-wrap: wrap; gap: 8px;" [
    (mobileSceneBtn "Adaptive" "mdi:theme-light-dark" adaptiveReset {
      border-color = "[[[ return ${alActiveExpr} ? 'rgba(255, 181, 71, 0.45)' : '#222736'; ]]]";
      background = "[[[ return ${alActiveExpr} ? 'rgba(255, 181, 71, 0.12)' : '#14171f'; ]]]";
    })
    (mobileSceneBtn "Evening" "mdi:weather-sunset" (perform "light.turn_on" { area_id = "living_room"; }
      {
        brightness_pct = 40;
        color_temp_kelvin = 2700;
      }
    ) { })
    (mobileSceneBtn "Movie" "mdi:movie-open-outline" (perform "light.turn_on"
      { area_id = "living_room"; }
      {
        brightness_pct = 10;
        color_temp_kelvin = 2200;
      }
    ) { })
    (mobileSceneBtn "All off" "mdi:power" (perform "light.turn_off" { entity_id = "all"; } { }) { })
    (mobileSceneBtn "Leaving" "mdi:door-open" (
      perform "script.turn_on" { entity_id = "script.leaving"; } { }
      // {
        confirmation.text = "Turn off all lights and start the Roborock?";
      }
    ) { })
    (mobileSceneBtn "Assist" "mdi:microphone-outline" { action = "assist"; } { })
  ];

  mobileRoomTile =
    room:
    let
      lit = room ? light;
      temperature = "${room.sensor}_temperature";
      humidity = "${room.sensor}_humidity";
      isOn = "states['${room.light}'] && states['${room.light}'].state === 'on'";
    in
    {
      type = "custom:button-card";
      entity = if lit then room.light else temperature;
      inherit (room) name icon;
      tap_action = if hasControls room then navigate "#${room.id}" else navigate "/dashboard-climate";
      hold_action = {
        action = "more-info";
        entity = temperature;
      };
      grid_options.columns = 6;
      custom_fields = {
        sub =
          if lit then
            "[[[ const l = states['${room.light}']; if (l && l.state === 'on') { const k = l.attributes.color_temp_kelvin; return k ? 'On · ' + Math.round(k) + ' K' : 'Lights on'; } const c = states['climate.${room.thermostat}']; return c ? 'Target ' + c.attributes.temperature + '°' : 'Lights off'; ]]]"
          else if room ? thermostat then
            "[[[ const c = states['climate.${room.thermostat}']; return c ? (c.attributes.hvac_action === 'heating' ? 'Heating ' : 'Target ') + c.attributes.temperature + '°' : ''; ]]]"
          else
            "[[[ return helpers.localize(states['weather.forecast_home']); ]]]";
        val = ''
          [[[
            const t = parseFloat(states['${temperature}']?.state);
            const h = parseFloat(states['${humidity}']?.state);
            const hCls = '${room.id}' !== 'outside' && !isNaN(h) ? (h >= 65 ? 'bad' : h >= 58 ? 'warn' : "") : "";
            return '<span class="t">' + (isNaN(t) ? '—' : t.toFixed(1) + '°') + '</span>'
              + '<span class="h ' + hCls + '">' + (isNaN(h) ? "" : Math.round(h) + '%') + '</span>';
          ]]]
        '';
        foot =
          if room.id == "outside" then
            ''
              [[[
                const ah = parseFloat(states['sensor.outdoor_absolute_humidity']?.state);
                return '<span>' + (isNaN(ah) ? '—' : ah.toFixed(1) + ' g/m³') + '</span><span class="ok">outdoor</span>';
              ]]]
            ''
          else
            ''
              [[[
                const mw = parseFloat(states['sensor.${room.id}_mold_wall_temperature']?.state);
                const vent = states['binary_sensor.${room.id}_ventilate']?.state === 'on';
                return '<span>' + (isNaN(mw) ? "" : 'mold &lt;' + mw.toFixed(1) + '°') + '</span>'
                  + (vent ? '<span class="air">air out</span>' : '<span>ok</span>');
              ]]]
            '';
      };
      styles = {
        card = css (
          bentoCardCss
          // {
            height = "132px";
          }
          // (
            if lit then
              {
                background = "[[[ return ${isOn} ? 'linear-gradient(160deg, #272118 0%, #14171f 65%)' : '#14171f'; ]]]";
                border-color = "[[[ return ${isOn} ? 'rgba(255, 181, 71, 0.45)' : '#222736'; ]]]";
              }
            else
              { }
          )
        );
        grid = css {
          grid-template-areas = ''"n i" "sub i" "val val" "foot foot"'';
          grid-template-columns = "1fr 24px";
          grid-template-rows = "auto auto 1fr auto";
          text-align = "left";
        };
        icon = css {
          width = "20px";
          color =
            if lit then
              "[[[ return ${isOn} ? '${amber}' : 'var(--secondary-text-color)'; ]]]"
            else
              "var(--secondary-text-color)";
        };
        name = css {
          justify-self = "start";
          font-size = "14px";
          font-weight = "600";
        };
      };
      extra_styles = fieldReset + ''
        #sub { font-size: 11.5px; color: var(--secondary-text-color); margin-top: 2px; }
        #val { align-self: center; display: flex; align-items: baseline; gap: 6px; }
        #val .t { font-size: 28px; font-weight: 500; letter-spacing: -0.8px; }
        #val .h { font-size: 13px; color: var(--secondary-text-color); }
        #val .h.warn { color: ${amber}; font-weight: 500; }
        #val .h.bad { color: ${red}; font-weight: 500; }
        #foot { display: flex; justify-content: space-between; font-size: 11px; color: var(--secondary-text-color); }
        #foot .air { color: ${blue}; font-weight: 500; }
        #foot .ok { color: ${green}; }
      '';
    };

  mobileMoistureCard = {
    type = "custom:button-card";
    show_icon = false;
    show_name = false;
    tap_action = navigate "/dashboard-climate";
    hold_action.action = "none";
    grid_options.columns = "full";
    custom_fields = {
      content = ''
        [[[
          const ids = ${jsList (map (room: "sensor.${room.id}_absolute_humidity") rooms)};
          const vals = ids.map((e) => parseFloat(states[e]?.state)).filter((x) => !isNaN(x));
          const inside = vals.length ? vals.reduce((a, b) => a + b, 0) / vals.length : NaN;
          const outside = parseFloat(states['sensor.outdoor_absolute_humidity']?.state);
          const delta = !isNaN(inside) && !isNaN(outside) ? inside - outside : NaN;
          const pct = isNaN(inside) ? 0 : Math.min(100, Math.max(8, ((inside - 4) / 8) * 100));
          const pill = isNaN(delta) ? "" : delta >= 1 ? '<span class="pill">-' + delta.toFixed(1) + ' g/m³ dry outside</span>' : '<span class="pill muted">keep closed</span>';
          return '<div class="top"><div><div class="t">Air Moisture Delta</div><div class="s">Indoor ' + (isNaN(inside) ? '—' : inside.toFixed(1)) + ' vs Outdoor ' + (isNaN(outside) ? '—' : outside.toFixed(1)) + ' g/m³</div></div>' + pill + '</div>'
            + '<div class="bar"><div class="fill" style="width:' + pct.toFixed(0) + '%"></div></div>'
            + '<div class="ft"><span>Out ' + (isNaN(outside) ? '—' : outside.toFixed(1)) + '</span><span>Target &lt;8.0</span><span>Now ' + (isNaN(inside) ? '—' : inside.toFixed(1)) + ' g/m³</span></div>';
        ]]]
      '';
    };
    styles.card = css bentoCardCss;
    extra_styles = fieldReset + ''
      #container { grid-template-areas: "content" !important; grid-template-columns: minmax(0, 1fr) !important; text-align: left !important; }
      .top { display: flex; justify-content: space-between; align-items: flex-start; gap: 8px; }
      .t { font-size: 14px; font-weight: 600; }
      .s { font-size: 11.5px; color: var(--secondary-text-color); margin-top: 2px; }
      .pill { font-size: 11px; padding: 3px 9px; border-radius: 999px; background: rgba(79, 195, 247, 0.16); color: #9fdcf7; white-space: nowrap; }
      .pill.muted { background: rgba(255, 255, 255, 0.08); color: var(--secondary-text-color); }
      .bar { height: 6px; border-radius: 999px; background: #232838; overflow: hidden; margin: 10px 0 6px; }
      .fill { height: 100%; border-radius: 999px; background: linear-gradient(90deg, ${blue}, ${amber}); }
      .ft { display: flex; justify-content: space-between; font-size: 11px; color: var(--secondary-text-color); }
    '';
  };

  mobileEnergy = {
    type = "custom:button-card";
    show_icon = false;
    show_name = false;
    tap_action = navigate "/energy";
    hold_action.action = "none";
    grid_options.columns = 6;
    custom_fields.content = ''
      [[[
        const today = ${sum (map (s: "${s}_today") energySensors)};
        const yest = ${sum (map (s: "${s}_yesterday") energySensors)};
        return '<div class="hd"><span>Energy</span><ha-icon icon="mdi:flash"></ha-icon></div>'
          + '<div class="v">' + today.toFixed(2) + '<small>kWh</small></div>'
          + '<div class="ft">Yesterday ' + yest.toFixed(1) + '</div>';
      ]]]
    '';
    styles.card = css (bentoCardCss // { height = "116px"; });
    extra_styles = fieldReset + ''
      #container { grid-template-areas: "content" !important; grid-template-columns: minmax(0, 1fr) !important; text-align: left !important; }
      .hd { display: flex; justify-content: space-between; align-items: center; font-size: 13px; font-weight: 600; }
      .hd ha-icon { width: 18px; color: ${amber}; }
      .v { font-size: 26px; font-weight: 500; margin: 8px 0 4px; }
      .v small { font-size: 12px; color: var(--secondary-text-color); margin-left: 4px; }
      .ft { font-size: 11px; color: var(--secondary-text-color); }
    '';
  };

  mobileRoborock = {
    type = "custom:button-card";
    entity = vacuum;
    show_icon = false;
    show_name = false;
    tap_action = navigate "/dashboard-roboclean";
    hold_action.action = "none";
    grid_options.columns = 6;
    custom_fields.content = ''
      [[[
        const bat = Math.round(parseFloat(states['sensor.roborock_qv_35a_battery']?.state));
        const area = parseFloat(states['sensor.roborock_qv_35a_cleaning_area']?.state);
        return '<div class="hd"><span>Roborock</span><ha-icon icon="mdi:robot-vacuum"></ha-icon></div>'
          + '<div class="v">' + helpers.localize(entity) + '</div>'
          + '<div class="ft">' + (isNaN(bat) ? '—' : bat + ' %') + (isNaN(area) ? "" : ' · ' + area.toFixed(0) + ' m²') + '</div>';
      ]]]
    '';
    styles.card = css (bentoCardCss // { height = "116px"; });
    extra_styles = fieldReset + ''
      #container { grid-template-areas: "content" !important; grid-template-columns: minmax(0, 1fr) !important; text-align: left !important; }
      .hd { display: flex; justify-content: space-between; align-items: center; font-size: 13px; font-weight: 600; }
      .hd ha-icon { width: 18px; color: ${blue}; }
      .v { font-size: 20px; font-weight: 500; margin: 10px 0 6px; text-transform: capitalize; }
      .ft { font-size: 11px; color: var(--secondary-text-color); }
    '';
  };

  mediaCards = map (entity: {
    type = "media-control";
    inherit entity;
    grid_options.columns = "full";
    visibility = [
      {
        condition = "state";
        inherit entity;
        state = [
          "playing"
          "paused"
        ];
      }
    ];
  }) mediaPlayers;
in
{
  views = [
    {
      type = "sections";
      title = "Overview";
      path = "overview";
      icon = "mdi:home";
      theme = "Frosted Glass Dark Lite";
      max_columns = 3;
      sections = [
        # Desktop layout (Direction A: Refined Glass)
        {
          type = "grid";
          column_span = 3;
          visibility = desktopOnly;
          cards = [ hero ];
        }
        {
          type = "grid";
          column_span = 3;
          visibility = chipsVisibility;
          cards = [ chips ];
        }
        {
          type = "grid";
          column_span = 3;
          visibility = desktopOnly;
          cards = [ quick ];
        }
        {
          type = "grid";
          column_span = 2;
          visibility = desktopOnly;
          cards = map roomCard (rooms ++ [ outside ]);
        }
        {
          type = "grid";
          visibility = desktopOnly;
          cards = mediaCards ++ [
            agenda
            energy
            roborock
            adguard
          ];
        }

        # Mobile layout (Direction B: Minimal Bento)
        {
          type = "grid";
          visibility = mobileOnly;
          cards = [
            mobileTopbar
            mobileScenes
          ]
          ++ map mobileRoomTile (rooms ++ [ outside ])
          ++ [
            mobileMoistureCard
            mobileEnergy
            mobileRoborock
          ]
          ++ mediaCards
          ++ [
            agenda
            adguard
          ];
        }

        # Shared room popups (desktop + mobile)
        {
          type = "grid";
          column_span = 3;
          cards = map roomPopup (builtins.filter hasControls rooms);
        }
      ];
    }
  ];
}

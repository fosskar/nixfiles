let
  vacuum = "vacuum.roborock_qv_35a";
  prefix = "roborock_qv_35a";

  # xiaomi-vacuum-map-card only handles legacy call-service actions internally
  callService = service: service_data: {
    action = "call-service";
    inherit service service_data;
  };

  vacuumAction =
    {
      icon,
      tooltip,
      service,
      notStates ? [ ],
    }:
    {
      inherit icon tooltip;
      tap_action = callService service { entity_id = vacuum; };
    }
    // (
      if notStates != [ ] then
        {
          conditions = map (value_not: {
            entity = vacuum;
            inherit value_not;
          }) notStates;
        }
      else
        { }
    );

  fanSpeeds = [
    {
      value = "off";
      label = "Off";
    }
    {
      value = "quiet";
      label = "Quiet";
    }
    {
      value = "balanced";
      label = "Balanced";
    }
    {
      value = "turbo";
      label = "Turbo";
    }
    {
      value = "max";
      label = "Max";
    }
    {
      value = "custom";
      label = "Custom";
    }
    {
      value = "max_plus";
      label = "Max+";
    }
  ];

  fanSpeedIcon = speed: {
    menu_id = "fan_speed";
    icon = "mdi:fan-alert";
    inherit (speed) label;
    conditions = [
      {
        entity = vacuum;
        attribute = "fan_speed";
        inherit (speed) value;
      }
    ];
    tooltip = "Change fan speed";
    tap_action = callService "vacuum.set_fan_speed" {
      entity_id = vacuum;
      fan_speed = speed.value;
    };
  };

  consumableTile = tile_id: icon: label: sensor: {
    inherit tile_id icon label;
    unit = "h";
    multiplier = 0.0002777777777777778;
    entity = "sensor.${prefix}_${sensor}";
    precision = 0;
    translations = { };
  };

  statusTile = entity: name: icon: color: columns: {
    type = "tile";
    inherit
      entity
      name
      icon
      color
      ;
    tap_action.action = "none";
    grid_options = {
      inherit columns;
      rows = 1;
    };
  };
in
{
  views = [
    {
      type = "sections";
      title = "RoboClean";
      path = "roboclean";
      icon = "mdi:robot-vacuum";
      theme = "Frosted Glass Dark Lite";
      max_columns = 2;
      badges = [ ];
      header = {
        layout = "responsive";
        badges_position = "bottom";
        badges_wrap = "wrap";
      };
      sections = [
        {
          type = "grid";
          column_span = 2;
          cards = [
            {
              type = "custom:bubble-card";
              card_type = "button";
              entity = vacuum;
              name = "Roborock";
              icon = "mdi:robot-vacuum";
              button_type = "state";
              grid_options = {
                columns = 3;
                rows = 1;
              };
            }
            (statusTile "sensor.${prefix}_battery" "Battery" "mdi:battery" "green" 2)
            (statusTile "sensor.${prefix}_current_room" "Room" "mdi:map-marker" "cyan" 2)
            {
              type = "custom:bubble-card";
              card_type = "button";
              entity = "switch.${prefix}_do_not_disturb";
              name = "DND";
              icon = "mdi:moon-waning-crescent";
              button_type = "switch";
              styles = "ha-card { --bubble-accent-color: #ab47bc; }";
              grid_options = {
                columns = 2;
                rows = 1;
              };
            }
            (
              statusTile "sensor.${prefix}_vacuum_error" "Error" "mdi:check-circle-outline" "green" 3
              // {
                visibility = [
                  {
                    condition = "state";
                    entity = "sensor.${prefix}_vacuum_error";
                    state = "none";
                  }
                ];
              }
            )
            (
              statusTile "sensor.${prefix}_vacuum_error" "Error" "mdi:alert-circle-outline" "red" 3
              // {
                visibility = [
                  {
                    condition = "state";
                    entity = "sensor.${prefix}_vacuum_error";
                    state_not = "none";
                  }
                ];
              }
            )
            {
              type = "custom:xiaomi-vacuum-map-card";
              entity = vacuum;
              vacuum_platform = "Roborock";
              map_source.camera = "image.${prefix}_home";
              calibration_source.identity = true;
              map_locked = true;
              two_finger_pan = false;
              icons = [
                (vacuumAction {
                  icon = "mdi:play";
                  tooltip = "Start";
                  service = "vacuum.start";
                  notStates = [
                    "cleaning"
                    "error"
                    "returning"
                  ];
                })
                (vacuumAction {
                  icon = "mdi:pause";
                  tooltip = "Pause";
                  service = "vacuum.pause";
                  notStates = [
                    "docked"
                    "idle"
                    "error"
                    "paused"
                  ];
                })
                (vacuumAction {
                  icon = "mdi:stop";
                  tooltip = "Stop";
                  service = "vacuum.stop";
                  notStates = [
                    "docked"
                    "idle"
                    "error"
                    "paused"
                  ];
                })
                (vacuumAction {
                  icon = "mdi:home-map-marker";
                  tooltip = "Return to base";
                  service = "vacuum.return_to_base";
                  notStates = [
                    "docked"
                    "returning"
                  ];
                })
                (vacuumAction {
                  icon = "mdi:target-variant";
                  tooltip = "Clean spot";
                  service = "vacuum.clean_spot";
                  notStates = [
                    "docked"
                    "error"
                    "cleaning"
                    "returning"
                  ];
                })
                (vacuumAction {
                  icon = "mdi:map-marker";
                  tooltip = "Locate";
                  service = "vacuum.locate";
                })
              ]
              ++ map fanSpeedIcon fanSpeeds
              ++ [
                {
                  icon = "mdi:fan-alert";
                  conditions = map (speed: {
                    entity = vacuum;
                    attribute = "fan_speed";
                    value_not = speed.value;
                  }) fanSpeeds;
                  tooltip = "Change fan speed";
                  tap_action = callService "vacuum.set_fan_speed" {
                    entity_id = vacuum;
                    fan_speed = "off";
                  };
                }
                {
                  type = "menu";
                  menu_id = "water_box_mode";
                  icon_id = "water_box_mode";
                  available_values_attribute = "options";
                  icon = "mdi:water";
                  icon_mapping = {
                    off = "mdi:water-remove";
                    mild = "mdi:water-minus";
                    moderate = "mdi:water";
                    intense = "mdi:water-plus";
                    custom = "mdi:water-sync";
                  };
                  tap_action = callService "select.select_option" {
                    option = "[[value]]";
                    entity_id = "[[entity_id]]";
                  };
                  entity = "select.${prefix}_mop_intensity";
                }
                {
                  type = "menu";
                  menu_id = "mop_mode";
                  icon_id = "mop_mode";
                  available_values_attribute = "options";
                  icon = "mdi:water";
                  icon_mapping = {
                    standard = "mdi:standard-definition";
                    deep = "mdi:high-definition";
                    deep_plus = "mdi:ultra-high-definition";
                    custom = "mdi:fit-to-screen-outline";
                  };
                  tap_action = callService "select.select_option" {
                    option = "[[value]]";
                    entity_id = "[[entity_id]]";
                  };
                  entity = "select.${prefix}_mop_mode";
                }
              ];
              tiles = [
                {
                  tile_id = "fan_speed";
                  entity = vacuum;
                  label = "Fan speed";
                  attribute = "fan_speed";
                  icon = "mdi:fan";
                  translations = builtins.listToAttrs (
                    map (speed: {
                      name = speed.value;
                      value = speed.label;
                    }) fanSpeeds
                  );
                }
                (consumableTile "main_brush_left" "mdi:brush" "Main brush left" "main_brush_time_left")
                (consumableTile "sensor_dirty_left" "mdi:eye-outline" "Sensors left" "sensor_time_left")
                (consumableTile "filter_left" "mdi:air-filter" "Filter left" "filter_time_left")
                (consumableTile "side_brush_left" "mdi:brush" "Side brush left" "side_brush_time_left")
                {
                  tile_id = "cleaning_count";
                  icon = "mdi:counter";
                  label = "Cleaning count";
                  entity = "sensor.${prefix}_total_cleaning_count";
                  precision = 0;
                  translations = { };
                }
                {
                  tile_id = "cleaned_area";
                  icon = "mdi:texture-box";
                  label = "Cleaned area";
                  unit = "m²";
                  precision = 2;
                  entity = "sensor.${prefix}_cleaning_area";
                  translations = { };
                }
                {
                  tile_id = "cleaning_time";
                  icon = "mdi:history";
                  label = "Cleaning time";
                  unit = "min";
                  multiplier = 0.016667;
                  entity = "sensor.${prefix}_cleaning_time";
                  precision = 0;
                  translations = { };
                }
              ];
              map_modes = [
                {
                  name = "Zone cleanup";
                  icon = "mdi:select-drag";
                  run_immediately = false;
                  coordinates_rounding = true;
                  coordinates_to_meters_divider = 1000;
                  selection_type = "MANUAL_RECTANGLE";
                  max_selections = 5;
                  repeats_type = "INTERNAL";
                  max_repeats = 3;
                  service_call_schema = {
                    service = "vacuum.send_command";
                    service_data = {
                      command = "app_zoned_clean";
                      params = "[[selection]]";
                      entity_id = "[[entity_id]]";
                    };
                  };
                  predefined_selections = [ ];
                  variables = { };
                }
                {
                  name = "Pin & Go";
                  icon = "mdi:map-marker-plus";
                  run_immediately = false;
                  coordinates_rounding = true;
                  coordinates_to_meters_divider = 1000;
                  selection_type = "MANUAL_POINT";
                  max_selections = 999;
                  repeats_type = "NONE";
                  max_repeats = 1;
                  service_call_schema = {
                    service = "roborock.set_vacuum_goto_position";
                    service_data = {
                      x = "[[point_x]]";
                      y = "[[point_y]]";
                      entity_id = "[[entity_id]]";
                    };
                  };
                  predefined_selections = [ ];
                  variables = { };
                }
              ];
              additional_presets = [ ];
              grid_options = {
                columns = "full";
                rows = 8;
              };
            }
          ];
        }
      ];
    }
  ];
}

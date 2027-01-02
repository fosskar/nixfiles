let
  statTile = entity: name: icon: color: {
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

  toggleCard = entity: name: icon: accent: {
    type = "custom:bubble-card";
    card_type = "button";
    inherit entity name icon;
    button_type = "switch";
    styles = "ha-card { --bubble-accent-color: ${accent}; }";
    grid_options.columns = 6;
  };

  pauseAction = {
    action = "perform-action";
    perform_action = "script.turn_on";
    target.entity_id = "script.pause_adguard";
  };
in
{
  views = [
    {
      type = "sections";
      title = "AdGuard Home";
      path = "adguard";
      icon = "mdi:shield-check";
      theme = "Frosted Glass Dark Lite";
      max_columns = 2;
      sections = [
        {
          type = "grid";
          column_span = 2;
          cards = [
            {
              type = "custom:bubble-card";
              card_type = "button";
              entity = "switch.adguard_home_protection";
              name = "AdGuard Protection";
              icon = "mdi:shield-check";
              button_type = "switch";
              styles = "ha-card { --bubble-accent-color: #4caf50; }";
              grid_options.columns = 8;
              tap_action = {
                action = "toggle";
                confirmation.text = "Really toggle AdGuard protection for the whole network?";
              };
            }
            {
              type = "tile";
              entity = "script.pause_adguard";
              name = "Pause 10 min";
              icon = "mdi:timer-pause-outline";
              color = "amber";
              hide_state = true;
              tap_action = pauseAction;
              icon_tap_action = pauseAction;
              grid_options.columns = 4;
            }
          ];
        }
        {
          type = "grid";
          cards = [
            {
              type = "heading";
              heading = "DNS stats";
              icon = "mdi:dns";
            }
            (statTile "sensor.adguard_home_dns_queries" "Queries" "mdi:dns" "blue")
            (statTile "sensor.adguard_home_dns_queries_blocked" "Blocked" "mdi:shield-off-outline" "red")
            (statTile "sensor.adguard_home_dns_queries_blocked_ratio" "Block Rate" "mdi:percent" "amber")
            (statTile "sensor.adguard_home_average_processing_speed" "Avg Speed" "mdi:speedometer" "teal")
          ];
        }
        {
          type = "grid";
          cards = [
            {
              type = "heading";
              heading = "Filters";
              icon = "mdi:filter";
            }
            (toggleCard "switch.adguard_home_filtering" "Filtering" "mdi:filter" "#4caf50")
            (toggleCard "switch.adguard_home_safe_browsing" "Safe Browsing" "mdi:web-check" "#26c6da")
            (toggleCard "switch.adguard_home_parental_control" "Parental" "mdi:account-child" "#ff9800")
            (toggleCard "switch.adguard_home_safe_search" "Safe Search" "mdi:search-web" "#ab47bc")
            (toggleCard "switch.adguard_home_query_log" "Query Log" "mdi:text-box-search-outline" "#5c6bc0")
          ];
        }
        {
          type = "grid";
          cards = [
            {
              type = "custom:mini-graph-card";
              grid_options.columns = "full";
              entities = [
                {
                  entity = "sensor.adguard_home_dns_queries_blocked_ratio";
                  name = "Block %";
                  color = "#ef5350";
                }
              ];
              hours_to_show = 168;
              points_per_hour = 0.5;
              line_width = 3;
              font_size = 75;
              min = 0;
              max = 100;
              animate = true;
              show = {
                name = true;
                icon = false;
                state = true;
                legend = false;
                fill = true;
                labels = true;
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
              entities = [
                {
                  entity = "sensor.adguard_home_average_processing_speed";
                  name = "Speed";
                  color = "#26c6da";
                }
              ];
              hours_to_show = 168;
              points_per_hour = 0.5;
              line_width = 3;
              font_size = 75;
              animate = true;
              show = {
                name = true;
                icon = false;
                state = true;
                legend = false;
                fill = true;
                labels = true;
              };
            }
          ];
        }
      ];
    }
  ];
}

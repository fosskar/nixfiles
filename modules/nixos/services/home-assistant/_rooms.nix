# Shared room metadata used by home-assistant.nix and _dashboards/.
# Note: the bedroom Aqara sensor is currently named "Bed Room" in zigbee2mqtt (hence bed_room);
# once renamed there and in Home Assistant's entity registry, update only `sensor` below.
[
  {
    id = "living_room";
    name = "Living Room";
    icon = "mdi:sofa";
    accent = "#ffb547";
    weatherColor = "#ef5350";
    sensor = "sensor.temperature_and_humidity_sensor_aqara_living_room";
    light = "light.living_room_bulbs";
    thermostat = "thermostat_living_room_sonoff";
  }
  {
    id = "bedroom";
    name = "Bedroom";
    icon = "mdi:bed";
    accent = "#9575cd";
    weatherColor = "#42a5f5";
    sensor = "sensor.temperature_and_humidity_sensor_aqara_bed_room";
    thermostat = "thermostat_bedroom_sonoff";
  }
  {
    id = "office";
    name = "Office";
    icon = "mdi:desk";
    accent = "#4db6ac";
    weatherColor = "#66bb6a";
    sensor = "sensor.temperature_and_humidity_sensor_aqara_office";
    thermostat = "thermostat_office_sonoff";
  }
]

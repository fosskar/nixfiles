{
  lib,
  buildGoModule,
}:
buildGoModule {
  pname = "remote-open";
  version = "0.1.0";

  src = ./src;

  vendorHash = null;

  env.CGO_ENABLED = 0;
  ldflags = [
    "-s"
    "-w"
  ];

  meta = {
    description = "forward xdg-open, file opens, and notify-send from a headless workspace host to the attached client";
    license = lib.licenses.publicDomain;
    mainProgram = "remote-open";
    platforms = lib.platforms.linux;
  };
}

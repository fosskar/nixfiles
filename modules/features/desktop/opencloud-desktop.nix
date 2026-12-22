{
  nixfiles.features.opencloud-desktop.homeManager =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      # wrapQtAppsHook execs .opencloud-wrapped, so applicationFilePath() resolves
      # to the unwrapped binary: self-written ~/.config/autostart/OpenCloud.desktop
      # and self-restarts bypass the Qt wrapper (losing NIXPKGS_QT6_QML_IMPORT_PATH
      # and QtQuick.Controls), --cmd looks for .opencloud-wrappedcmd, and Wayland
      # baseName() becomes empty.
      opencloud-desktop = pkgs.opencloud-desktop.overrideAttrs (old: {
        postPatch = (old.postPatch or "") + ''
          substituteInPlace src/libsync/common/utility_unix.cpp \
            --replace-fail $'bool Utility::hasSystemLaunchOnStartup(const QString &appName)\n{\n    Q_UNUSED(appName)\n    return false;\n}' \
              $'bool Utility::hasSystemLaunchOnStartup(const QString &appName)\n{\n    Q_UNUSED(appName)\n    return true;\n}' \
            --replace-fail $'void Utility::setLaunchOnStartup(const QString &appName, const QString &guiName, bool enable)\n{' \
              $'void Utility::setLaunchOnStartup(const QString &appName, const QString &guiName, bool enable)\n{\n    if (hasSystemLaunchOnStartup(appName)) {\n        return;\n    }' \
            --replace-fail 'return QCoreApplication::applicationFilePath();' \
              'return QCoreApplication::applicationDirPath() + QStringLiteral("/opencloud");'

                    substituteInPlace src/gui/main.cpp \
                      --replace-fail 'QCoreApplication::applicationFilePath() + QStringLiteral("cmd")' \
                        'QCoreApplication::applicationDirPath() + QStringLiteral("/opencloudcmd")' \
                      --replace-fail 'app.setDesktopFileName(QFileInfo(app.applicationFilePath()).baseName());' \
                        'app.setDesktopFileName(QStringLiteral("opencloud"));'

                    substituteInPlace src/libsync/common/restartmanager.cpp \
                      --replace-fail 'QString pathToLaunch = QCoreApplication::applicationFilePath();' \
                        'QString pathToLaunch = QCoreApplication::applicationDirPath() + QStringLiteral("/opencloud");'
        '';

        # Session QML2_IMPORT_PATH hides QtQuick.Controls from opencloud-desktop.
        qtWrapperArgs = (old.qtWrapperArgs or [ ]) ++ [
          "--unset"
          "QML2_IMPORT_PATH"
        ];
      });
    in
    {
      home.packages = [ opencloud-desktop ];

      # Clean up any previously self-written autostart entry pointing at .opencloud-wrapped.
      home.activation.removeOpencloudAutostart = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
        run rm -f ${lib.escapeShellArg "${config.xdg.configHome}/autostart/OpenCloud.desktop"}
      '';

      # after noctalia.service (Type=notify), so the tray watcher exists when opencloud registers its icon
      systemd.user.services.opencloud-desktop = {
        Unit = {
          Description = "OpenCloud Desktop";
          PartOf = [ "graphical-session.target" ];
          After = [
            "graphical-session.target"
            "noctalia.service"
          ];
        };
        Service.ExecStart = lib.getExe' opencloud-desktop "opencloud";
        Install.WantedBy = [ "graphical-session.target" ];
      };
    };
}

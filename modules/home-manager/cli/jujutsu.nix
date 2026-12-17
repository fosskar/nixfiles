_: {
  nixfiles.features.jujutsu.homeManager =
    _:
    let
      email = "117449098+fosskar@users.noreply.github.com";
      name = "fosskar";
    in
    {
      programs = {
        jjui.enable = true;
        jujutsu = {
          enable = true;
          settings = {
            user = {
              inherit email name;
            };

            ui.editor = "micro";
            revsets.git-sign-on-push = "~signed() & mine()";
            remotes = {
              origin = {
                auto-track-bookmarks = "glob:*";
              };
            };
            # signing.key is per-user; "keep" avoids YubiKey prompts on local rewrites (git-sign-on-push signs).
            signing = {
              backend = "ssh";
              behavior = "keep";
            };
            snapshot = {
              max-new-file-size = 16000000; # ~16mb
              auto-update-stale = true;
            };
          };
        };
      };
    };
}

_: {
  nixfiles.features.radicle.client.configure =
    {
      lazy ? false,
    }:
    {
      homeManager =
        if lazy then
          { services.radicle.node.lazy.enable = true; }
        else
          {
            # Upstream radicle-node unit has no [Install] without lazy sockets.
            systemd.user.services.radicle-node.Install.WantedBy = [ "default.target" ];
          };
    };

  nixfiles.features.radicle.client.homeManager =
    { pkgs, ... }:
    {
      programs.radicle = {
        enable = true;
        settings = {
          node = {
            alias = "fosskar";
            fetch.signedReferences.featureLevel.minimum = "parent";
          };
          preferredSeeds = [
            "z6Mkfs9BG9u9P6mzwH1ioSQiS6TbpXGUHiAWrmVjYtLnzP9G@nixworker.s:8776"
          ];
          web.pinned.repositories = [
            "rad:z4X1gDvBMpZLyzkQEj7dCMpurwqkV" # nixfiles
          ];
        };
      };

      services.radicle.node.enable = true;

      # Clear stale control.sock from crashes so radicle-node can restart.
      systemd.user.services.radicle-node.Service.ExecStartPre =
        "${pkgs.coreutils}/bin/rm -f %h/.radicle/node/control.sock";

      home.packages = [
        (pkgs.writeShellScriptBin "rad-delegate" ''
          set -euo pipefail
          dids=(
            did:key:z6MkuikgFx2EtrJufK4vYELecHj7Qg5cTpBRZHhsb8t9M8Qq # desktop
            did:key:z6Mkqumzp6etEF91c57YnvHkrwq4DkUqVusTSTdychiEDLLJ # laptop
            did:key:z6MkjNSSqPTQm5AnKdmgVom22nr4ZK57bj7dSm1gZeFX4MxN # nixworker
          )

          for rid in $(rad node inventory); do
            delegates=$(rad inspect "$rid" --delegates)
            missing=()
            for did in "''${dids[@]}"; do
              if ! printf '%s\n' "$delegates" | grep -Fqx "$did"; then
                missing+=(--delegate "$did")
              fi
            done

            if (( ''${#missing[@]} == 0 )); then
              echo "✓ $rid already has all device delegates"
              continue
            fi

            rad id update --repo "$rid" --title "add device" "''${missing[@]}"
            rad sync --announce "$rid"
          done
        '')
        # one-shot identity fetch from proton-pass on new machine; needs prior `pass-cli login`
        (pkgs.writeShellScriptBin "radicle-fetch-key" ''
          set -euo pipefail
          mkdir -p "$HOME/.radicle/keys"
          chmod 700 "$HOME/.radicle/keys"

          ${pkgs.proton-pass-cli}/bin/pass-cli item view \
            --vault-name Personal \
            --item-title "Radicle fosskar" \
            --field "Private Key" \
            --output human \
            > "$HOME/.radicle/keys/radicle"
          chmod 600 "$HOME/.radicle/keys/radicle"

          ${pkgs.proton-pass-cli}/bin/pass-cli item view \
            --vault-name Personal \
            --item-title "Radicle fosskar" \
            --field "Public Key" \
            --output human \
            > "$HOME/.radicle/keys/radicle.pub"

          echo "✓ radicle keys fetched into ~/.radicle/keys"
        '')
      ];
    };
}

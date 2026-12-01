_: {
  flake.modules.nixos.hermesSignal =
    {
      lib,
      pkgs,
      self,
      ...
    }:
    let
      # upstream's signal adapter sends raw local file paths to signal-cli over
      # http json-rpc, which fails with Permission denied because signal-cli
      # runs as its own user and hermes chmods HERMES_HOME to 0700. it also
      # omits voiceNote: true on send_voice. encoding attachments as RFC 2397
      # data URIs keeps both services isolated and renders voice replies as
      # native inline Signal voice bubbles
      signalAttachmentsPlugin = pkgs.runCommand "signal-attachments" { } ''
        mkdir -p "$out"
        cat > "$out/plugin.yaml" <<'EOF'
        manifest_version: 1
        name: signal-attachments
        version: 0.1.0
        description: Inline Signal attachments as RFC 2397 data URIs and set voiceNote on voice replies
        EOF
        cat > "$out/__init__.py" <<'EOF'
        import asyncio
        import base64
        import mimetypes
        import re
        from pathlib import Path

        from gateway.platforms.base import SendResult
        from plugins.platforms.signal import adapter as _signal_adapter
        from plugins.platforms.signal import standalone as _signal_standalone

        _MIME_BY_EXT = {
            ".aac": "audio/aac",
            ".gif": "image/gif",
            ".jpeg": "image/jpeg",
            ".jpg": "image/jpeg",
            ".m4a": "audio/mp4",
            ".mp3": "audio/mpeg",
            ".mp4": "video/mp4",
            ".ogg": "audio/ogg",
            ".opus": "audio/ogg",
            ".pdf": "application/pdf",
            ".png": "image/png",
            ".wav": "audio/wav",
            ".webp": "image/webp",
        }


        def _encode_attachment(item: str) -> str:
            if not isinstance(item, str) or item.startswith("data:"):
                return item
            path = Path(item)
            if not path.is_file():
                return item
            mime = _MIME_BY_EXT.get(path.suffix.lower()) or mimetypes.guess_type(path.name)[0] or "application/octet-stream"
            safe_name = re.sub(r"[;\r\n]", "_", path.name)
            encoded = base64.b64encode(path.read_bytes()).decode("ascii")
            return f"data:{mime};filename={safe_name};base64,{encoded}"


        def register(ctx) -> None:
            cls = _signal_adapter.SignalAdapter
            if getattr(cls, "_signal_attachments_patched", False):
                return

            orig_rpc = cls._rpc
            orig_send_voice = cls.send_voice
            orig_send_batch = _signal_standalone._signal_send_batch

            async def _patched_rpc(self, method, params, *args, **kwargs):
                if method == "send" and isinstance(params, dict) and params.get("attachments"):
                    attachments = await asyncio.to_thread(
                        lambda items=params["attachments"]: [_encode_attachment(a) for a in items]
                    )
                    params = {**params, "attachments": attachments}
                return await orig_rpc(self, method, params, *args, **kwargs)

            async def _patched_send_voice(self, chat_id, audio_path, caption=None, reply_to=None, **kwargs):
                if not kwargs.get("is_voice", True):
                    return await orig_send_voice(
                        self, chat_id, audio_path, caption=caption, reply_to=reply_to, **kwargs
                    )
                await self._stop_typing_indicator(chat_id)
                try:
                    file_size = Path(audio_path).stat().st_size
                except FileNotFoundError:
                    return SendResult(success=False, error=f"Audio file not found: {audio_path}")
                if file_size > _signal_adapter.SIGNAL_MAX_ATTACHMENT_SIZE:
                    return SendResult(success=False, error=f"Audio too large ({file_size} bytes)")
                params = await self._with_target(
                    {
                        "account": self.account,
                        "message": caption or "",
                        "attachments": [audio_path],
                        "voiceNote": True,
                    },
                    chat_id,
                )
                _, err = await self._rpc_send(params, "RPC send audio failed")
                return err or SendResult(success=True)

            async def _patched_send_batch(post, scheduler, rl, idx, n_batches, att_batch, batch_message, target):
                if att_batch:
                    att_batch = await asyncio.to_thread(
                        lambda items=att_batch: [_encode_attachment(a) for a in items]
                    )
                return await orig_send_batch(post, scheduler, rl, idx, n_batches, att_batch, batch_message, target)

            cls._rpc = _patched_rpc
            cls.send_voice = _patched_send_voice
            _signal_standalone._signal_send_batch = _patched_send_batch
            cls._signal_attachments_patched = True
        EOF
      '';
    in
    {
      imports = [ self.modules.nixos.signalCli ];

      services.hermes-agent = {
        extraPlugins = [ signalAttachmentsPlugin ];

        managed.settings = {
          plugins.enabled = [ "signal-attachments" ];
          platforms.signal = {
            gateway_restart_notification = lib.mkDefault false;
            reply_to_mode = lib.mkDefault "off";
            typing_indicator = lib.mkDefault true;
          };
        };

        managed.environment = {
          # signal-cli.nix binds its http daemon to this loopback address
          SIGNAL_HTTP_URL = "http://127.0.0.1:18081";
          SIGNAL_ALLOW_ALL_USERS = "false";
        };
      };
    };
}

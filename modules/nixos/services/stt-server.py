"""openai-style speech-to-text endpoint on faster-whisper, for silo"""

import os
import signal
import threading
import time
from pathlib import Path
from typing import Annotated

import uvicorn
from fastapi import FastAPI, File, Form, UploadFile
from fastapi.responses import HTMLResponse, PlainTextResponse
from faster_whisper import WhisperModel, decode_audio

app = FastAPI()
lock = threading.Lock()
model = None
last_used = 0.0


def load_model():
    return WhisperModel(
        os.environ["STT_MODEL"],
        device="cuda",
        compute_type="int8_float16",
    )


def release_when_idle(idle_seconds):
    # dropping the model keeps a 240 MiB cuda context; only an exit frees
    # all vram. systemd restarts the server with nothing loaded
    while True:
        time.sleep(5)
        with lock:
            if model and time.monotonic() - last_used > idle_seconds:
                os.kill(os.getpid(), signal.SIGTERM)
                return


@app.get("/", response_class=HTMLResponse)
def index():
    return Path(os.environ["STT_UI_HTML"]).read_text(encoding="utf-8")


@app.get("/health")
def health():
    return {"status": "ok"}


def allowed_languages():
    raw = os.environ.get("STT_LANGUAGES", "")
    return [lang.strip().lower() for lang in raw.split(",") if lang.strip()]


def pick_language(loaded_model, audio, asked: str, vad_filter: bool):
    code = (asked or "").strip().lower().replace("_", "-").split("-")[0]
    if code:
        return code
    allowed = allowed_languages()
    if not allowed:
        return None
    if len(allowed) == 1:
        return allowed[0]
    try:
        _, _, probs = loaded_model.detect_language(
            audio, vad_filter=vad_filter
        )
    except Exception:
        _, _, probs = loaded_model.detect_language(audio)
    sub = {lang: prob for lang, prob in probs if lang in allowed}
    return max(sub, key=sub.get) if sub else None


@app.post("/v1/audio/transcriptions")
def transcribe(
    file: Annotated[UploadFile, File()],
    language: Annotated[str, Form()] = "",
    # on unless a client says otherwise: without it whisper turns silence into
    # repeated filler words. silo sends the field itself
    vad_filter: Annotated[bool, Form()] = True,
    # openai's default; silo asks for verbose_json
    response_format: Annotated[str, Form()] = "json",
):
    global model, last_used
    verbose = response_format == "verbose_json"
    audio = decode_audio(file.file)
    with lock:
        if model is None:
            model = load_model()
            last_used = time.monotonic()
        chosen_lang = pick_language(model, audio, language, vad_filter)
        segments, info = model.transcribe(
            audio,
            language=chosen_lang,
            vad_filter=vad_filter,
            word_timestamps=verbose,
            condition_on_previous_text=False,
            temperature=0,
        )
        # silo joins the words with spaces, so they have to be whole words
        result = [
            {
                "id": index,
                "start": segment.start,
                "end": segment.end,
                "text": segment.text,
                "words": [
                    {"word": word.word, "start": word.start, "end": word.end}
                    for word in segment.words or []
                ],
            }
            for index, segment in enumerate(segments)
        ]
        last_used = time.monotonic()
    text = "".join(segment["text"] for segment in result)
    if response_format == "text":
        return PlainTextResponse(text)
    if not verbose:
        return {"text": text}
    return {
        "task": "transcribe",
        "language": info.language,
        "duration": info.duration,
        "text": text,
        "segments": result,
    }


if __name__ == "__main__":
    idle_seconds = int(os.environ.get("STT_IDLE_SECONDS", "0"))
    if idle_seconds > 0:
        threading.Thread(
            target=release_when_idle,
            args=(idle_seconds,),
            daemon=True,
        ).start()
    else:
        # preload when staying resident so the first request has no cold start
        model = load_model()
    uvicorn.run(
        app,
        host=os.environ["STT_HOST"],
        port=int(os.environ["STT_PORT"]),
    )

"""openai-style speech-to-text endpoint on faster-whisper, for silo"""

import os
import signal
import threading
import time
from pathlib import Path
from typing import Annotated

import numpy as np
import uvicorn
from fastapi import FastAPI, File, Form, UploadFile
from fastapi.responses import HTMLResponse, PlainTextResponse
from faster_whisper import WhisperModel, decode_audio
from faster_whisper.transcribe import restore_speech_timestamps
from faster_whisper.vad import VadOptions, collect_chunks, get_speech_timestamps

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
    # exiting frees the 240 MiB cuda context; systemd restarts clean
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


def pick_language(m, audio, asked: str):
    code = (asked or "").strip().lower().replace("_", "-").split("-")[0]
    if code:
        return code
    allowed = allowed_languages()
    if not allowed:
        return None
    if len(allowed) == 1:
        return allowed[0]
    _, _, probs = m.detect_language(audio)
    sub = {lang: prob for lang, prob in probs if lang in allowed}
    return max(sub, key=sub.get) if sub else None


@app.post("/v1/audio/transcriptions")
def transcribe(
    file: Annotated[UploadFile, File()],
    language: Annotated[str, Form()] = "",
    # default on to stop whisper hallucinating filler words on silence
    vad_filter: Annotated[bool, Form()] = True,
    response_format: Annotated[str, Form()] = "json",
):
    global model, last_used
    verbose = response_format == "verbose_json"
    audio = decode_audio(file.file)
    with lock:
        if model is None:
            model = load_model()
            last_used = time.monotonic()
        sampling_rate = model.feature_extractor.sampling_rate
        duration = audio.shape[0] / sampling_rate
        # run silero vad once so detect_language and transcribe share the trimmed audio
        speech_chunks = None
        work_audio = audio
        if vad_filter:
            speech_chunks = get_speech_timestamps(audio, VadOptions())
            if speech_chunks:
                audio_chunks, _ = collect_chunks(audio, speech_chunks)
                work_audio = np.concatenate(audio_chunks, axis=0)
            else:
                work_audio = np.array([], dtype=np.float32)

        if work_audio.size == 0:
            chosen_lang = None
            result = []
        else:
            chosen_lang = pick_language(model, work_audio, language)
            segments, info = model.transcribe(
                work_audio,
                language=chosen_lang,
                vad_filter=False,
                word_timestamps=verbose,
                condition_on_previous_text=False,
                temperature=0,
            )
            if speech_chunks:
                segments = restore_speech_timestamps(
                    segments, speech_chunks, sampling_rate
                )
            chosen_lang = info.language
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
        "language": chosen_lang,
        "duration": duration,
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
        model = load_model()
    uvicorn.run(
        app,
        host=os.environ["STT_HOST"],
        port=int(os.environ["STT_PORT"]),
    )

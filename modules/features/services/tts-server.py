"""openai-style text-to-speech endpoint on k2-fsa/OmniVoice"""

import io
import os
import signal
import subprocess
import threading
import time
from pathlib import Path

import soundfile as sf
import torch
import uvicorn
from fastapi import FastAPI, HTTPException
from fastapi.responses import HTMLResponse, Response
from omnivoice import OmniVoice, VoiceClonePrompt
from omnivoice.models.omnivoice import _resolve_instruct
from pydantic import BaseModel
from transformers import BitsAndBytesConfig

app = FastAPI()
lock = threading.Lock()
model = None
last_used = 0.0
voice_prompts: dict[str, tuple[tuple[int, int], VoiceClonePrompt]] = {}

PRESET_INSTRUCTS = {
    "alloy": "male, young adult, low pitch",
    "warm": "male, young adult, low pitch",
    "male": "male, young adult, low pitch",
    "onyx": "male, middle-aged, low pitch",
    "deep": "male, middle-aged, low pitch",
    "echo": "male, young adult, moderate pitch",
    "nova": "female, young adult, moderate pitch",
    "female": "female, young adult, moderate pitch",
    "shimmer": "female, young adult, high pitch",
}

FORMAT_SPEC = {
    "opus": ("audio/ogg", ["-c:a", "libopus", "-b:a", "64k", "-f", "ogg"]),
    "ogg": ("audio/ogg", ["-c:a", "libopus", "-b:a", "64k", "-f", "ogg"]),
    "mp3": ("audio/mpeg", ["-c:a", "libmp3lame", "-q:a", "3", "-f", "mp3"]),
    "flac": ("audio/flac", ["-c:a", "flac", "-f", "flac"]),
    "wav": ("audio/wav", None),
    "pcm": ("audio/pcm", ["-f", "s16le", "-acodec", "pcm_s16le"]),
}


class SpeechRequest(BaseModel):
    input: str
    model: str = "omnivoice"
    voice: str = "warm"
    response_format: str = "opus"
    speed: float = 1.0
    instructions: str | None = None
    lang_code: str | None = None


def load_model():
    torch.backends.cuda.matmul.allow_tf32 = True
    repo = os.environ.get("TTS_MODEL", "k2-fsa/OmniVoice")
    quant = os.environ.get("TTS_QUANTIZATION", "bf16").lower()
    kwargs = {"device_map": {"": "cuda:0"}}
    if quant == "4bit":
        kwargs["quantization_config"] = BitsAndBytesConfig(
            load_in_4bit=True,
            bnb_4bit_compute_dtype=torch.bfloat16,
            bnb_4bit_quant_type="nf4",
        )
    elif quant == "8bit":
        kwargs["quantization_config"] = BitsAndBytesConfig(load_in_8bit=True)
    else:
        kwargs["dtype"] = torch.bfloat16
    loaded = OmniVoice.from_pretrained(repo, **kwargs)
    # bidirectional diffusion recomputes the full sequence; kv cache is pure
    # overhead
    if hasattr(loaded, "llm") and hasattr(loaded.llm, "config"):
        loaded.llm.config.use_cache = False
    return loaded


def release_when_idle(idle_seconds):
    # exiting frees the cuda context completely; systemd restarts clean
    while True:
        time.sleep(5)
        with lock:
            if model and time.monotonic() - last_used > idle_seconds:
                os.kill(os.getpid(), signal.SIGTERM)
                return


def parse_instruct(raw: str | None) -> str | None:
    if not raw or not raw.strip():
        return None
    try:
        return _resolve_instruct(raw)
    except ValueError:
        # ignore free-form openai style prompts omnivoice does not understand
        return None


def resolve_voice(loaded_model, voice: str, instructions: str | None):
    parsed_instructions = parse_instruct(instructions)
    if parsed_instructions:
        return None, parsed_instructions
    key = (voice or "").strip()
    if not key or key.lower() == "auto":
        return None, None
    voices_dir = Path(os.environ.get("TTS_VOICES_DIR", ""))
    safe = Path(key).name
    if voices_dir.is_dir() and safe == key:
        pt_file = voices_dir / f"{key}.pt"
        if pt_file.is_file():
            stamp = (pt_file.stat().st_mtime_ns, 0)
            cached = voice_prompts.get(key)
            if cached and cached[0] == stamp:
                return cached[1], None
            prompt = VoiceClonePrompt.load(str(pt_file))
            voice_prompts[key] = (stamp, prompt)
            return prompt, None
        wav_file = voices_dir / f"{key}.wav"
        if wav_file.is_file():
            txt_file = voices_dir / f"{key}.txt"
            stamp = (
                wav_file.stat().st_mtime_ns,
                txt_file.stat().st_mtime_ns if txt_file.is_file() else 0,
            )
            cached = voice_prompts.get(key)
            if cached and cached[0] == stamp:
                return cached[1], None
            ref_text = (
                txt_file.read_text(encoding="utf-8").strip()
                if txt_file.is_file()
                else None
            )
            prompt = loaded_model.create_voice_clone_prompt(
                ref_audio=str(wav_file),
                ref_text=ref_text,
            )
            voice_prompts[key] = (stamp, prompt)
            return prompt, None
    preset = PRESET_INSTRUCTS.get(key.lower())
    if preset:
        return None, preset
    parsed_key = parse_instruct(key) if "," in key else None
    if parsed_key:
        return None, parsed_key
    return None, PRESET_INSTRUCTS["warm"]


def encode_audio(samples, sample_rate: int, fmt: str) -> tuple[bytes, str]:
    media_type, ff_args = FORMAT_SPEC.get(fmt, FORMAT_SPEC["opus"])
    buf = io.BytesIO()
    sf.write(buf, samples, sample_rate, format="WAV", subtype="PCM_16")
    wav_bytes = buf.getvalue()
    if ff_args is None:
        return wav_bytes, media_type
    proc = subprocess.run(
        [
            "ffmpeg",
            "-hide_banner",
            "-loglevel",
            "error",
            "-f",
            "wav",
            "-i",
            "pipe:0",
            *ff_args,
            "pipe:1",
        ],
        input=wav_bytes,
        capture_output=True,
        check=True,
    )
    return proc.stdout, media_type


@app.get("/", response_class=HTMLResponse)
def index():
    return Path(os.environ["TTS_UI_HTML"]).read_text(encoding="utf-8")


@app.get("/health")
def health():
    return {"status": "ok"}


@app.get("/v1/voices")
def list_voices():
    cloned = set()
    voices_dir = Path(os.environ.get("TTS_VOICES_DIR", ""))
    if voices_dir.is_dir():
        for ext in ("*.wav", "*.pt"):
            for path in voices_dir.glob(ext):
                if path.is_file():
                    cloned.add(path.stem)
    return {
        "cloned": sorted(cloned),
        "presets": list(PRESET_INSTRUCTS.keys()),
    }


@app.get("/v1/audio/voices")
def list_audio_voices():
    info = list_voices()
    return {"voices": info["cloned"] + info["presets"]}


@app.post("/v1/audio/speech")
def speech(req: SpeechRequest):
    global model, last_used
    text = req.input.strip()
    if not text:
        raise HTTPException(status_code=400, detail="empty input")
    fmt = req.response_format.lower()
    if fmt not in FORMAT_SPEC:
        msg = f"unsupported format: {fmt}"
        raise HTTPException(status_code=400, detail=msg)
    steps = int(os.environ.get("TTS_NUM_STEPS", "20"))
    speed = max(0.5, min(2.0, float(req.speed or 1.0)))
    with lock:
        if model is None:
            model = load_model()
            last_used = time.monotonic()
        clone, instruct = resolve_voice(model, req.voice, req.instructions)
        gen_kwargs = {
            "text": text,
            "num_step": steps,
            "speed": speed,
        }
        if req.lang_code:
            gen_kwargs["language"] = req.lang_code
        if clone is not None:
            gen_kwargs["voice_clone_prompt"] = clone
        elif instruct:
            gen_kwargs["instruct"] = instruct
        audio = model.generate(**gen_kwargs)
        sr = int(getattr(model, "sampling_rate", 24000))
        last_used = time.monotonic()
    payload, media_type = encode_audio(audio[0], sr, fmt)
    return Response(content=payload, media_type=media_type)


if __name__ == "__main__":
    idle_seconds = int(os.environ.get("TTS_IDLE_SECONDS", "300"))
    if idle_seconds > 0:
        threading.Thread(
            target=release_when_idle,
            args=(idle_seconds,),
            daemon=True,
        ).start()
    else:
        model = load_model()
        # warm up cuda/cudnn kernels so the first real request is fast
        model.generate(
            text="Ready.",
            num_step=4,
            instruct=PRESET_INSTRUCTS["warm"],
        )
        torch.cuda.empty_cache()
    uvicorn.run(
        app,
        host=os.environ["TTS_HOST"],
        port=int(os.environ["TTS_PORT"]),
    )

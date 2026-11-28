#!/usr/bin/env python3
"""Termux-friendly transcription wrapper for clipify.

Uses Groq/OpenAI Whisper API when GROQ_API_KEY or OPENAI_API_KEY is set,
otherwise falls back to local whisper.cpp (whisper-cli) with a quantized
tiny.en model. Outputs OpenAI-Whisper-compatible JSON (with word timestamps)
and .txt so build_ass.py works unchanged.

Usage: transcribe.py INPUT_MEDIA --output_dir DIR [--model tiny.en] [--language en] [--local]
"""
import argparse
import json
import os
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

WHISPER_CLI = shutil.which("whisper-cli") or os.path.expanduser("~/.local/bin/whisper-cli")
MODEL_DIR = Path(os.path.expanduser("~/.local/share/whisper.cpp/models"))


def run(cmd):
    subprocess.run(cmd, check=True)


def to_wav16k(src: Path, dst: Path):
    run(["ffmpeg", "-y", "-i", str(src), "-vn", "-ac", "1", "-ar", "16000", str(dst)])


def find_local_model(model: str) -> Path:
    candidates = [
        MODEL_DIR / f"ggml-{model}-q5_1.bin",
        MODEL_DIR / f"ggml-{model}-q5_0.bin",
        MODEL_DIR / f"ggml-{model}.bin",
    ]
    for p in candidates:
        if p.exists():
            return p
    raise FileNotFoundError(
        f"No ggml model found for '{model}' in {MODEL_DIR}. "
        f"Checked: {', '.join(str(c) for c in candidates)}"
    )


def _ts_to_sec(ms_val) -> float:
    return float(ms_val) / 1000.0


def convert_whispercpp_json(raw: dict) -> dict:
    """Convert whisper.cpp -ojf JSON to OpenAI Whisper JSON with segment words."""
    segments = []
    for item in raw.get("transcription", []):
        off = item.get("offsets", {})
        seg_start = _ts_to_sec(off.get("from", 0))
        seg_end = _ts_to_sec(off.get("to", 0))
        words = []
        cur_word = ""
        w_start = None
        w_end = None
        for tok in item.get("tokens", []):
            txt = tok.get("text", "")
            if txt.startswith("[_") and txt.endswith("]"):
                continue
            toff = tok.get("offsets", {})
            ts = _ts_to_sec(toff.get("from", 0))
            te = _ts_to_sec(toff.get("to", 0))
            if txt.startswith(" ") and cur_word:
                words.append({"start": w_start, "end": w_end, "word": cur_word})
                cur_word = txt.lstrip()
                w_start = ts
                w_end = te
            else:
                if w_start is None:
                    w_start = ts
                cur_word += txt.lstrip() if not cur_word else txt
                w_end = te
        if cur_word:
            words.append({"start": w_start if w_start is not None else seg_start,
                          "end": w_end if w_end is not None else seg_end,
                          "word": cur_word})
        segments.append({
            "start": seg_start,
            "end": seg_end,
            "text": item.get("text", "").strip(),
            "words": words,
        })
    return {"text": " ".join(s["text"] for s in segments).strip(), "segments": segments}


def transcribe_local(wav_path: Path, model: str, language: str, threads: int) -> dict:
    if not Path(WHISPER_CLI).exists():
        raise FileNotFoundError(f"whisper-cli not found at {WHISPER_CLI}")
    model_path = find_local_model(model)
    with tempfile.TemporaryDirectory() as td:
        out_prefix = Path(td) / "out"
        cmd = [
            WHISPER_CLI,
            "-m", str(model_path),
            "-f", str(wav_path),
            "-t", str(threads),
            "-ojf",
            "-of", str(out_prefix),
        ]
        if language:
            cmd += ["-l", language]
        run(cmd)
        raw = json.loads((out_prefix.with_suffix(".json")).read_text())
    return convert_whispercpp_json(raw)


def _curl_whisper_api(chunk_path: Path, url: str, api_key: str, model: str, language: str) -> dict:
    cmd = [
        "curl", "-sS", "-X", "POST", url,
        "-H", f"Authorization: Bearer {api_key}",
        "-F", f"file=@{chunk_path}",
        "-F", f"model={model}",
        "-F", "response_format=verbose_json",
        "-F", "timestamp_granularities[]=word",
        "-F", "timestamp_granularities[]=segment",
    ]
    if language:
        cmd += ["-F", f"language={language}"]
    out = subprocess.check_output(cmd, text=True)
    data = json.loads(out)
    if "error" in data:
        raise RuntimeError(f"API error: {data['error']}")
    return data


def transcribe_api(src: Path, provider: str, api_key: str, language: str) -> dict:
    url = (
        "https://api.groq.com/openai/v1/audio/transcriptions"
        if provider == "groq"
        else "https://api.openai.com/v1/audio/transcriptions"
    )
    model = "whisper-large-v3-turbo" if provider == "groq" else "whisper-1"
    with tempfile.TemporaryDirectory() as td:
        td_path = Path(td)
        # Split into 20-minute 32kbps opus-in-ogg chunks (<5 MB each, well under 25 MB limit)
        pattern = str(td_path / "chunk_%03d.ogg")
        run([
            "ffmpeg", "-y", "-i", str(src), "-vn", "-ac", "1", "-ar", "16000",
            "-c:a", "libopus", "-b:a", "32k", "-f", "segment", "-segment_time", "1200",
            pattern,
        ])
        chunks = sorted(td_path.glob("chunk_*.ogg"))
        all_segments = []
        all_texts = []
        offset = 0.0
        for ch in chunks:
            dur_str = subprocess.check_output(
                ["ffprobe", "-v", "error", "-show_entries", "format=duration",
                 "-of", "default=noprint_wrappers=1:nokey=1", str(ch)],
                text=True,
            ).strip()
            dur = float(dur_str)
            res = _curl_whisper_api(ch, url, api_key, model, language)
            all_texts.append(res.get("text", "").strip())
            top_words = res.get("words", [])
            segs = res.get("segments", [])
            for s in segs:
                s_start = float(s["start"]) + offset
                s_end = float(s["end"]) + offset
                seg_words = s.get("words") or [
                    w for w in top_words
                    if float(w["start"]) >= float(s["start"]) - 0.05
                    and float(w["end"]) <= float(s["end"]) + 0.05
                ]
                norm_words = [
                    {"start": float(w["start"]) + offset, "end": float(w["end"]) + offset, "word": w["word"].strip()}
                    for w in seg_words
                ]
                all_segments.append({
                    "start": s_start,
                    "end": s_end,
                    "text": s.get("text", "").strip(),
                    "words": norm_words,
                })
            offset += dur
    return {"text": " ".join(all_texts).strip(), "segments": all_segments}


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("input", type=Path)
    ap.add_argument("--output_dir", type=Path, default=Path(tempfile.gettempdir()) / "clipify")
    ap.add_argument("--model", default="tiny.en")
    ap.add_argument("--language", default="en")
    ap.add_argument("--threads", type=int, default=6)
    ap.add_argument("--local", action="store_true", help="Force local whisper.cpp even if API key is set")
    args = ap.parse_args()

    args.output_dir.mkdir(parents=True, exist_ok=True)
    stem = args.input.stem
    out_json = args.output_dir / f"{stem}.json"
    out_txt = args.output_dir / f"{stem}.txt"

    groq_key = os.environ.get("GROQ_API_KEY")
    openai_key = os.environ.get("OPENAI_API_KEY")

    if not args.local and groq_key:
        print("Using Groq Whisper API (whisper-large-v3-turbo)...", file=sys.stderr)
        result = transcribe_api(args.input, "groq", groq_key, args.language)
    elif not args.local and openai_key:
        print("Using OpenAI Whisper API (whisper-1)...", file=sys.stderr)
        result = transcribe_api(args.input, "openai", openai_key, args.language)
    else:
        print(f"Using local whisper-cli ({args.model})...", file=sys.stderr)
        with tempfile.TemporaryDirectory() as td:
            wav_path = Path(td) / "audio.wav"
            if args.input.suffix.lower() == ".wav":
                wav_path = args.input
            else:
                to_wav16k(args.input, wav_path)
            result = transcribe_local(wav_path, args.model, args.language, args.threads)

    out_json.write_text(json.dumps(result, indent=2))
    out_txt.write_text("\n".join(f"[{s['start']:.2f}-{s['end']:.2f}] {s['text']}" for s in result["segments"]) + "\n")
    print(f"Wrote {out_json} and {out_txt} ({len(result['segments'])} segments)", file=sys.stderr)


if __name__ == "__main__":
    main()

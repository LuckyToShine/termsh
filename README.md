# termsh

Termux setup scripts and adapted AI agent skills for downloading and clipping videos on Android.

## `termux-clip.sh`

Sets up a Termux video-clipping environment in one pass:

- Creates `~/clips/`
- Installs `ffmpeg`, `python`, `python-numpy`, `curl`, and `yt-dlp`
- Installs the Termux-adapted `clipify` skill and `claude-code-video-toolkit-ffmpeg` skill into both `~/.claude/skills/` and `~/.gemini/skills/`
- Compiles `whisper.cpp` (`whisper-cli`) into `~/.local/bin/` and downloads `ggml-tiny.en-q5_1.bin` (~31 MB) into `~/.local/share/whisper.cpp/models/`

### Usage

From a cloned repo:

```bash
git clone https://github.com/LuckyToShine/termsh.git ~/termsh
cd ~/termsh
chmod +x termux-clip.sh
./termux-clip.sh
```

Or run directly:

```bash
curl -fsSL https://raw.githubusercontent.com/LuckyToShine/termsh/main/termux-clip.sh | bash
```

Skip the local `whisper.cpp` build if you prefer Groq or OpenAI Whisper APIs (`GROQ_API_KEY` / `OPENAI_API_KEY`):

```bash
./termux-clip.sh --api-only
```

## Included Skills

- `skills/clipify/` — Termux-adapted `clipify` (`SKILL.md` + `scripts/`):
  - Removed macOS `-hwaccel videotoolbox` decode flags
  - Uses `$PREFIX/tmp/clipify` instead of `/tmp/clipify`
  - Uses `termux-open` instead of `open`
  - Adds `scripts/transcribe.py`, which routes to Groq (`whisper-large-v3-turbo`) or OpenAI (`whisper-1`) when an API key is set, and falls back to local `whisper-cli` with `ggml-tiny.en-q5_1.bin`, outputting OpenAI-Whisper-compatible JSON + `.txt` for `build_ass.py`
- `skills/claude-code-video-toolkit-ffmpeg/` — FFmpeg skill (`SKILL.md`)

# termsh

Termux setup scripts, skill sync CLI (`termsh`), and adapted AI agent skills for Android.

## `termsh` (Skill Sync CLI)

Syncs your NixOS-declared AI agent skills (`skills.txt`) from PC to Termux.

### PC Setup (NixOS)

1. Add the manifest generator to `/etc/nixos/home.nix`:

```nix
home.file."termsh/skills.txt".text = ''
  https://github.com/DietrichGebert/ponytail|skills/ponytail|
  https://github.com/addyosmani/agent-skills|skills/*|
  https://github.com/AgriciDaniel/claude-obsidian|skills/*|agents:agents
  https://github.com/eugeniughelbur/obsidian-second-brain|.|commands:commands
  https://github.com/amosblomqvist/learnharness|skills/learnharness|
  https://github.com/emilkowalski/skills|skills/*|
  https://github.com/vercel-labs/skills|skills/*|
  https://github.com/SimoneAvogadro/android-reverse-engineering-skill|plugins/android-reverse-engineering/skills/*|
  https://github.com/janestreet/agent_skills|*|agents_root
'';
```

2. Ensure `~/.local/bin` is on your `PATH`, then run `~/termsh/termsh copy` once (it self-installs to `~/.local/bin/termsh`).
3. After each `nixos-rebuild`, run:

```bash
termsh copy
```

### Phone Setup (Termux)

```bash
pkg install nodejs git
git clone https://github.com/LuckyToShine/termsh.git ~/termsh
export PATH="$HOME/.local/bin:$PATH"
~/termsh/termsh paste
```

After the first run, sync updates anytime with:

```bash
termsh paste
```

On Termux, or anywhere a local `claude-video-vision` skill already exists, `termsh paste` leaves that skill alone; pass `--force-video-vision` to overwrite it.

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

## `cleansm`

Shows how much space photos and videos use in `/storage/emulated/0`, and deletes them on request. It always skips `Documents/obsidian` and `Termux`. Needs storage access (`termux-setup-storage`); uses `fd` if installed, otherwise `find`.

```bash
cp ~/termsh/cleansm ~/.local/bin/cleansm && chmod +x ~/.local/bin/cleansm
cleansm           # dry run: count, total size, largest folders
cleansm --apply   # delete everything found, permanently
```

## Included Skills

- `skills/clipify/` — Termux-adapted `clipify` (`SKILL.md` + `scripts/`):
  - Removed macOS `-hwaccel videotoolbox` decode flags
  - Uses `$PREFIX/tmp/clipify` instead of `/tmp/clipify`
  - Uses `termux-open` instead of `open`
  - Adds `scripts/transcribe.py`, which routes to Groq (`whisper-large-v3-turbo`) or OpenAI (`whisper-1`) when an API key is set, and falls back to local `whisper-cli` with `ggml-tiny.en-q5_1.bin`, outputting OpenAI-Whisper-compatible JSON + `.txt` for `build_ass.py`
- `skills/claude-code-video-toolkit-ffmpeg/` — FFmpeg skill (`SKILL.md`)

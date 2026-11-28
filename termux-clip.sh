#!/data/data/com.termux/files/usr/bin/bash
set -euo pipefail

REPO_URL="${TERMSH_REPO_URL:-https://github.com/LuckyToShine/termsh.git}"
API_ONLY=0

usage() {
  cat <<'EOF'
Usage: termux-clip.sh [--api-only] [--help]

Sets up a Termux clipping environment:
  1. Creates ~/clips/
  2. Installs ffmpeg, python, python-numpy, curl, and yt-dlp
  3. Installs Termux-adapted clipify and claude-code-video-toolkit-ffmpeg
     skills into ~/.claude/skills/ and ~/.gemini/skills/
  4. Builds whisper.cpp (whisper-cli) and downloads ggml-tiny.en-q5_1.bin (31 MB)

Options:
  --api-only   Skip building whisper.cpp and downloading the local model
               (use GROQ_API_KEY or OPENAI_API_KEY at runtime instead)
  -h, --help   Show this help message
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --api-only)
      API_ONLY=1
      shift
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      echo "Unknown option: $1" >&2
      usage >&2
      exit 1
      ;;
  esac
done

if [[ -z "${PREFIX:-}" ]] || [[ ! -d "${PREFIX:-}" ]]; then
  echo "Error: PREFIX is not set. Run this script inside Termux." >&2
  exit 1
fi

TMP_BASE="${TMPDIR:-$PREFIX/tmp}"
mkdir -p "$TMP_BASE" "$HOME/clips" "$HOME/.local/bin" "$HOME/.local/share"

echo "[1/5] Installing Termux packages..."
pkg update -y
PKGS=(ffmpeg python python-pip python-numpy curl git)
if [[ "$API_ONLY" -eq 0 ]]; then
  PKGS+=(cmake clang make)
fi
pkg install -y "${PKGS[@]}"

echo "[2/5] Installing yt-dlp..."
pip install -U yt-dlp

echo "[3/5] Installing AI skills (clipify + ffmpeg)..."
SCRIPT_DIR=""
if [[ -n "${BASH_SOURCE[0]:-}" && -f "${BASH_SOURCE[0]}" ]]; then
  SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
fi

CLEANUP_DIR=""
if [[ -n "$SCRIPT_DIR" && -d "$SCRIPT_DIR/skills/clipify" && -d "$SCRIPT_DIR/skills/claude-code-video-toolkit-ffmpeg" ]]; then
  SKILLS_SRC="$SCRIPT_DIR/skills"
else
  CLEANUP_DIR="$(mktemp -d "$TMP_BASE/termsh.XXXXXX")"
  trap 'rm -rf "$CLEANUP_DIR"' EXIT
  git clone --depth 1 "$REPO_URL" "$CLEANUP_DIR/repo"
  SKILLS_SRC="$CLEANUP_DIR/repo/skills"
fi

for target_root in "$HOME/.claude/skills" "$HOME/.gemini/skills"; do
  mkdir -p "$target_root"
  rm -rf "$target_root/clipify" "$target_root/claude-code-video-toolkit-ffmpeg"
  cp -r "$SKILLS_SRC/clipify" "$target_root/clipify"
  cp -r "$SKILLS_SRC/claude-code-video-toolkit-ffmpeg" "$target_root/claude-code-video-toolkit-ffmpeg"
  chmod +x "$target_root/clipify/scripts/"*.py
done

if [[ "$API_ONLY" -eq 0 ]]; then
  echo "[4/5] Building whisper.cpp (whisper-cli) and downloading ggml-tiny.en-q5_1.bin..."
  WHISPER_DIR="$HOME/.local/share/whisper.cpp"
  if [[ ! -d "$WHISPER_DIR/.git" ]]; then
    git clone --depth 1 https://github.com/ggml-org/whisper.cpp.git "$WHISPER_DIR"
  fi
  cmake -S "$WHISPER_DIR" -B "$WHISPER_DIR/build" \
    -DBUILD_SHARED_LIBS=OFF \
    -DWHISPER_BUILD_EXAMPLES=ON \
    -DWHISPER_BUILD_TESTS=OFF
  cmake --build "$WHISPER_DIR/build" --target whisper-cli -j"$(nproc)"
  cp "$WHISPER_DIR/build/bin/whisper-cli" "$HOME/.local/bin/whisper-cli"
  chmod +x "$HOME/.local/bin/whisper-cli"

  MODEL_DIR="$WHISPER_DIR/models"
  MODEL_PATH="$MODEL_DIR/ggml-tiny.en-q5_1.bin"
  mkdir -p "$MODEL_DIR"
  if [[ ! -f "$MODEL_PATH" ]]; then
    curl -fSL -o "$MODEL_PATH" \
      https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-tiny.en-q5_1.bin
  fi
else
  echo "[4/5] Skipping local whisper.cpp build (--api-only)."
  echo "      Set GROQ_API_KEY or OPENAI_API_KEY before running clipify transcription."
fi

echo "[5/5] Checking PATH..."
for rc in "$HOME/.bashrc" "$HOME/.zshrc"; do
  if [[ -f "$rc" ]] && ! grep -q '\.local/bin' "$rc"; then
    printf '\nexport PATH="$HOME/.local/bin:$PATH"\n' >> "$rc"
  fi
done
if [[ ! -f "$HOME/.bashrc" && ! -f "$HOME/.zshrc" ]]; then
  printf 'export PATH="$HOME/.local/bin:$PATH"\n' > "$HOME/.bashrc"
fi

echo ""
echo "Setup complete:"
echo "  Clips dir : $HOME/clips"
echo "  yt-dlp    : $(command -v yt-dlp || echo 'installed via pip')"
echo "  ffmpeg    : $(command -v ffmpeg)"
echo "  Skills    : ~/.claude/skills/ and ~/.gemini/skills/"
if [[ "$API_ONLY" -eq 0 ]]; then
  echo "  whisper   : $HOME/.local/bin/whisper-cli"
  echo "  model     : $HOME/.local/share/whisper.cpp/models/ggml-tiny.en-q5_1.bin"
fi
if [[ ":$PATH:" != *":$HOME/.local/bin:"* ]]; then
  echo ""
  echo "Run: export PATH=\"\$HOME/.local/bin:\$PATH\" (or restart Termux)"
fi

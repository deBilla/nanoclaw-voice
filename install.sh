#!/usr/bin/env bash
# NanoClaw Voice — one-command installer
# Run from your nanoclaw-v2 directory:
#   bash <(curl -fsSL https://raw.githubusercontent.com/deBilla/nanoclaw-voice/main/install.sh)

set -euo pipefail

REPO="https://raw.githubusercontent.com/deBilla/nanoclaw-voice/main"
BOLD='\033[1m'; CYAN='\033[36m'; GREEN='\033[32m'; RED='\033[31m'; RESET='\033[0m'

info()    { echo -e "  ${CYAN}→${RESET} $*"; }
success() { echo -e "  ${GREEN}✓${RESET} $*"; }
fail()    { echo -e "  ${RED}✗${RESET} $*"; exit 1; }

echo -e "\n  ${BOLD}NanoClaw Voice${RESET} — STT (Whisper) + TTS (Kokoro)\n"

# ── Preflight ────────────────────────────────────────────────────────────────

[[ -f "package.json" ]] && grep -q '"nanoclaw"' package.json \
  || fail "Run this from your nanoclaw-v2 directory."

command -v docker >/dev/null 2>&1 || fail "Docker is required but not installed."
command -v node   >/dev/null 2>&1 || fail "Node.js is required but not installed."

# ── 1. Copy static files ─────────────────────────────────────────────────────

info "Copying docker-compose.voice.yml..."
curl -fsSL "$REPO/files/docker-compose.voice.yml" > docker-compose.voice.yml
success "docker-compose.voice.yml"

info "Copying voice MCP tool..."
mkdir -p container/agent-runner/src/mcp-tools
curl -fsSL "$REPO/files/mcp-tools/voice.ts" \
  > container/agent-runner/src/mcp-tools/voice.ts
success "container/agent-runner/src/mcp-tools/voice.ts"

# ── 2. Patch NanoClaw source files ───────────────────────────────────────────

info "Downloading patch script..."
PATCH_TMP=$(mktemp /tmp/nanoclaw-voice-patch.XXXXXX.js)
trap 'rm -f "$PATCH_TMP"' EXIT
curl -fsSL "$REPO/patch.js" > "$PATCH_TMP"

info "Patching NanoClaw source files..."
node "$PATCH_TMP"

# ── 3. Update agent voice instructions (CLAUDE.local.md) ─────────────────────

VOICE_SECTION='
## Voice (nanoclaw-voice)

**Inbound:** Voice notes are transcribed host-side before they reach you. You receive
them as `[Voice]: <text>` — read it like any other message. Never install packages for
transcription; it is handled for you. If you receive an audio attachment without a
`[Voice]:` prefix, the transcription service is temporarily down — ask the user to type.

**Outbound:** Call `speak({ text: "..." })` to send a voice reply. When the user'"'"'s
message starts with `[Voice]:`, always reply with both a text message and a `speak()`
call. Keep spoken replies concise (2–3 sentences for audio, full detail in text).'

found_any=0
for claude_local in groups/*/CLAUDE.local.md; do
  found_any=1
  if grep -q "nanoclaw-voice" "$claude_local" 2>/dev/null; then
    success "$(dirname "$claude_local")/CLAUDE.local.md already has voice instructions"
    continue
  fi
  printf '%s\n' "$VOICE_SECTION" >> "$claude_local"
  success "$(dirname "$claude_local")/CLAUDE.local.md updated"
done

if [[ $found_any -eq 0 ]]; then
  echo -e "\n  ${CYAN}ℹ${RESET}  No agent groups found in groups/ yet."
  echo -e "     When you create agent groups, re-run this script to add voice instructions."
fi

# ── 4. Update .env ────────────────────────────────────────────────────────────

info "Updating .env..."
touch .env
grep -q "TTS_URL"   .env || echo "TTS_URL=http://host.docker.internal:9001/v1/audio/speech" >> .env
grep -q "TTS_VOICE" .env || echo "TTS_VOICE=af_heart" >> .env
grep -q "TTS_MODEL" .env || echo "TTS_MODEL=kokoro" >> .env
success ".env updated"

# ── 5. Build ──────────────────────────────────────────────────────────────────

info "Building NanoClaw..."
pnpm run build
success "Build complete"

# ── 6. Start sidecars ─────────────────────────────────────────────────────────

info "Starting Whisper + Kokoro sidecars..."
docker compose -f docker-compose.voice.yml up -d
success "Sidecars started (Kokoro image may take a few minutes to download on first run)"

# ── 7. Restart NanoClaw ───────────────────────────────────────────────────────

info "Restarting NanoClaw..."
if launchctl list 2>/dev/null | grep -q "com.nanoclaw"; then
  SERVICE=$(launchctl list 2>/dev/null | grep "com.nanoclaw" | awk '{print $3}')
  launchctl kickstart -k "gui/$(id -u)/$SERVICE" 2>/dev/null \
    && success "NanoClaw restarted (launchd)"
elif systemctl --user is-active nanoclaw >/dev/null 2>&1; then
  systemctl --user restart nanoclaw && success "NanoClaw restarted (systemd)"
else
  echo -e "\n  ${BOLD}Restart NanoClaw manually to apply changes.${RESET}"
fi

# ── Done ──────────────────────────────────────────────────────────────────────

echo -e "
  ${GREEN}${BOLD}Voice support installed!${RESET}

  STT  Whisper is running on port 9000
       Voice notes are auto-transcribed before reaching your agent.

  TTS  Kokoro is running on port 9001 (${TTS_VOICE:-af_heart} voice)
       Change voice: edit TTS_VOICE in .env, restart NanoClaw.
       Change model: edit TTS_MODEL in .env (default: kokoro).
       Available voices: af_heart, af_bella, af_nicole, am_adam, am_michael, bf_emma, bm_george

  Your agent will now:
    • Read incoming voice notes as text ([Voice]: ...)
    • Reply with a voice message when you send a voice note
"

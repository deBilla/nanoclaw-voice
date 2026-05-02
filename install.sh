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

# ── 2. Patch index.ts (register voice tool) ──────────────────────────────────

INDEX="container/agent-runner/src/mcp-tools/index.ts"
if grep -q "voice.js" "$INDEX" 2>/dev/null; then
  success "voice tool already registered in index.ts"
else
  info "Registering voice tool in index.ts..."
  node -e "
    const fs = require('fs');
    let src = fs.readFileSync('$INDEX', 'utf8');
    src = src.replace(
      \"import './self-mod.js';\",
      \"import './self-mod.js';\nimport './voice.js';\"
    );
    fs.writeFileSync('$INDEX', src);
  "
  success "index.ts patched"
fi

# ── 3. Patch whatsapp.ts (add transcribeAudio + call it) ─────────────────────

WA="src/channels/whatsapp.ts"
if grep -q "transcribeAudio" "$WA" 2>/dev/null; then
  success "whatsapp.ts already has transcribeAudio"
else
  info "Patching whatsapp.ts..."
  node -e "
    const fs = require('fs');
    let src = fs.readFileSync('$WA', 'utf8');

    // Insert transcribeAudio function before downloadInboundMedia
    const transcribeFn = \`
    /** Transcribe an audio file via the local Whisper sidecar. Returns null if unavailable. */
    async function transcribeAudio(filePath: string): Promise<string | null> {
      const whisperUrl = process.env.WHISPER_URL ?? 'http://localhost:9000';
      try {
        const buffer = fs.readFileSync(filePath);
        const form = new FormData();
        form.append('audio_file', new Blob([buffer]), path.basename(filePath));
        const res = await fetch(
          \\\`\\\${whisperUrl}/asr?encode=true&task=transcribe&output=txt\\\`,
          { method: 'POST', body: form, signal: AbortSignal.timeout(30_000) },
        );
        if (!res.ok) return null;
        return (await res.text()).trim() || null;
      } catch {
        return null;
      }
    }

    \`;
    src = src.replace(
      '    /** Download media from an inbound message',
      transcribeFn + '    /** Download media from an inbound message'
    );

    // Insert transcription call after downloadInboundMedia
    const transcribeCall = \`
            // Transcribe voice notes / audio messages if Whisper sidecar is running.
            // On failure, replace the raw attachment with an inline note so the agent
            // never sees an inaccessible file path and knows exactly what to do.
            if (normalized.audioMessage) {
              const audioIdx = attachments.findIndex((a) => a.type === 'audio');
              if (audioIdx !== -1) {
                const transcript = await transcribeAudio(path.join(DATA_DIR, attachments[audioIdx].localPath));
                if (transcript) {
                  content = content ? \\\`\\\${content}\\\\n[Voice]: \\\${transcript}\\\` : \\\`[Voice]: \\\${transcript}\\\`;
                  attachments.splice(audioIdx, 1);
                } else {
                  content = content
                    ? \\\`\\\${content}\\\\n[Voice message — transcription unavailable, ask the user to type]\\\`
                    : '[Voice message — transcription unavailable, ask the user to type]';
                  attachments.splice(audioIdx, 1);
                }
              }
            }

    \`;
    src = src.replace(
      '            // Skip empty protocol messages (no text and no attachments)',
      transcribeCall + '            // Skip empty protocol messages (no text and no attachments)'
    );

    fs.writeFileSync('$WA', src);
  "
  success "whatsapp.ts patched"
fi

# ── 4. Patch config.ts (add TTS_URL + TTS_VOICE to readEnvFile) ──────────────

CONFIG="src/config.ts"
if grep -q "TTS_URL" "$CONFIG" 2>/dev/null; then
  success "config.ts already has TTS vars"
else
  info "Patching config.ts..."
  node -e "
    const fs = require('fs');
    let src = fs.readFileSync('$CONFIG', 'utf8');
    src = src.replace(
      \"readEnvFile(['ASSISTANT_NAME', 'ASSISTANT_HAS_OWN_NUMBER', 'ONECLI_URL', 'ONECLI_API_KEY', 'TZ'])\",
      \"readEnvFile(['ASSISTANT_NAME', 'ASSISTANT_HAS_OWN_NUMBER', 'ONECLI_URL', 'ONECLI_API_KEY', 'TZ', 'TTS_URL', 'TTS_VOICE'])\"
    );
    // Add exports after MAX_CONCURRENT_CONTAINERS line
    src = src.replace(
      'export const MAX_CONCURRENT_CONTAINERS',
      \`export const TTS_URL = process.env.TTS_URL || envConfig.TTS_URL;
export const TTS_VOICE = process.env.TTS_VOICE || envConfig.TTS_VOICE;
export const MAX_CONCURRENT_CONTAINERS\`
    );
    fs.writeFileSync('$CONFIG', src);
  "
  success "config.ts patched"
fi

# ── 5. Patch container-runner.ts (import + pass env to container) ─────────────

RUNNER="src/container-runner.ts"
if grep -q "TTS_URL" "$RUNNER" 2>/dev/null; then
  success "container-runner.ts already passes TTS vars"
else
  info "Patching container-runner.ts..."
  node -e "
    const fs = require('fs');
    let src = fs.readFileSync('$RUNNER', 'utf8');
    // Add to imports
    src = src.replace(
      '  TIMEZONE,\n} from \'./config.js\';',
      '  TIMEZONE,\n  TTS_URL,\n  TTS_VOICE,\n} from \'./config.js\';'
    );
    // Pass to container
    src = src.replace(
      \"  args.push('-e', \\\`TZ=\\\${TIMEZONE}\\\`);\",
      \`  args.push('-e', \\\`TZ=\\\${TIMEZONE}\\\`);

  // Voice TTS — forward so the speak MCP tool can reach the local Kokoro sidecar.
  if (TTS_URL) args.push('-e', \\\`TTS_URL=\\\${TTS_URL}\\\`);
  if (TTS_VOICE) args.push('-e', \\\`TTS_VOICE=\\\${TTS_VOICE}\\\`);\`
    );
    fs.writeFileSync('$RUNNER', src);
  "
  success "container-runner.ts patched"
fi

# ── 6. Update .env ────────────────────────────────────────────────────────────

info "Updating .env..."
touch .env
grep -q "TTS_URL"   .env || echo "TTS_URL=http://host.docker.internal:9001/v1/audio/speech" >> .env
grep -q "TTS_VOICE" .env || echo "TTS_VOICE=af_heart" >> .env
success ".env updated"

# ── 7. Build ──────────────────────────────────────────────────────────────────

info "Building NanoClaw..."
pnpm run build
success "Build complete"

# ── 8. Start sidecars ─────────────────────────────────────────────────────────

info "Starting Whisper + Kokoro sidecars..."
docker compose -f docker-compose.voice.yml up -d
success "Sidecars started (Kokoro image may take a few minutes to download on first run)"

# ── 9. Restart NanoClaw ───────────────────────────────────────────────────────

info "Restarting NanoClaw..."
if launchctl list 2>/dev/null | grep -q "com.nanoclaw"; then
  SERVICE=$(launchctl list 2>/dev/null | grep "com.nanoclaw" | awk '{print $3}')
  launchctl kickstart -k "gui/$(id -u)/$SERVICE" 2>/dev/null && success "NanoClaw restarted (launchd)"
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

  TTS  Kokoro is running on port 9001 (af_heart voice)
       Change voice by editing TTS_VOICE in .env, then restart NanoClaw.
       Available voices: af_heart, af_bella, af_nicole, am_adam, am_michael, bf_emma, bm_george

  Your agent will now:
    • Read incoming voice notes as text ([Voice]: ...)
    • Reply with a voice message when you send a voice note
"

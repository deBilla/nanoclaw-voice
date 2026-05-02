#!/usr/bin/env node
// nanoclaw-voice patch script
// Applies all TypeScript source patches needed to add voice support to NanoClaw v2.
// Run from your nanoclaw-v2 directory (install.sh does this automatically).

'use strict';
const fs = require('fs');

const G = '\x1b[32m', C = '\x1b[36m', R = '\x1b[31m', X = '\x1b[0m';
const ok   = (m) => console.log(`  ${G}✓${X} ${m}`);
const info = (m) => console.log(`  ${C}→${X} ${m}`);
const bail = (m, detail) => {
  console.error(`\n  ${R}✗ PATCH FAILED${X}: ${m}`);
  if (detail) console.error(`    ${detail}`);
  console.error(`\n  Your NanoClaw version may differ from what nanoclaw-voice expects.`);
  console.error(`  Please file an issue at: https://github.com/deBilla/nanoclaw-voice/issues\n`);
  process.exit(1);
};

function read(file) {
  try { return fs.readFileSync(file, 'utf8'); }
  catch (e) { bail(`Cannot read ${file}`, e.message); }
}

function need(src, needle, file) {
  if (!src.includes(needle))
    bail(`Anchor not found in ${file}`, `Looking for: ${JSON.stringify(needle.slice(0, 80))}`);
}

// Use a replacer fn to prevent $& / $1 / $` special handling in String.replace
const rep = (src, a, b) => src.replace(a, () => b);

// ── 1. src/channels/whatsapp.ts ──────────────────────────────────────────────
(function patchWhatsapp() {
  const FILE = 'src/channels/whatsapp.ts';
  if (!fs.existsSync(FILE)) {
    console.log(`  \x1b[33m⚠\x1b[0m  ${FILE} not found — WhatsApp channel not installed yet.`);
    console.log(`     Install it with /add-whatsapp, then re-run this script to add STT.`);
    return;
  }
  let src = read(FILE);
  if (src.includes('transcribeAudio')) { ok(`already patched: ${FILE}`); return; }
  info(`patching ${FILE}...`);

  // Insert transcribeAudio() function before downloadInboundMedia
  const FN_ANCHOR = '    /** Download media from an inbound message, save to /workspace/attachments/. */';
  need(src, FN_ANCHOR, FILE);

  const TRANSCRIBE_FN = [
    '    /** Transcribe an audio file via the local Whisper sidecar. Returns null if unavailable. */',
    '    async function transcribeAudio(filePath: string): Promise<string | null> {',
    "      const whisperUrl = process.env.WHISPER_URL ?? 'http://localhost:9000';",
    '      try {',
    '        const buffer = fs.readFileSync(filePath);',
    '        const form = new FormData();',
    "        form.append('audio_file', new Blob([buffer]), path.basename(filePath));",
    '        const res = await fetch(',
    '          `${whisperUrl}/asr?encode=true&task=transcribe&output=txt`,',
    "          { method: 'POST', body: form, signal: AbortSignal.timeout(30_000) },",
    '        );',
    '        if (!res.ok) return null;',
    '        return (await res.text()).trim() || null;',
    '      } catch {',
    '        return null;',
    '      }',
    '    }',
    '',
    '',
  ].join('\n');

  src = rep(src, FN_ANCHOR, TRANSCRIBE_FN + FN_ANCHOR);

  // Insert transcription call before "Skip empty protocol messages"
  const CALL_ANCHOR = '            // Skip empty protocol messages (no text and no attachments)';
  need(src, CALL_ANCHOR, FILE);

  const TRANSCRIBE_CALL = [
    '            // Transcribe voice notes / audio messages if Whisper sidecar is running.',
    '            // On failure, replace the raw attachment with an inline note so the agent',
    '            // never sees an inaccessible file path and knows exactly what to do.',
    '            if (normalized.audioMessage) {',
    "              const audioIdx = attachments.findIndex((a) => a.type === 'audio');",
    '              if (audioIdx !== -1) {',
    '                const transcript = await transcribeAudio(path.join(DATA_DIR, attachments[audioIdx].localPath));',
    '                if (transcript) {',
    '                  content = content ? `${content}\\n[Voice]: ${transcript}` : `[Voice]: ${transcript}`;',
    '                  attachments.splice(audioIdx, 1);',
    "                  log.info('Audio transcribed', { chars: transcript.length });",
    '                } else {',
    '                  content = content',
    '                    ? `${content}\\n[Voice message — transcription unavailable, ask the user to type]`',
    "                    : '[Voice message — transcription unavailable, ask the user to type]';",
    '                  attachments.splice(audioIdx, 1);',
    '                }',
    '              }',
    '            }',
    '',
    '',
  ].join('\n');

  src = rep(src, CALL_ANCHOR, TRANSCRIBE_CALL + CALL_ANCHOR);
  fs.writeFileSync(FILE, src);
  ok(FILE);
})();

// ── 2. container/agent-runner/src/mcp-tools/index.ts ─────────────────────────
(function patchIndex() {
  const FILE = 'container/agent-runner/src/mcp-tools/index.ts';
  let src = read(FILE);
  if (src.includes("voice.js")) { ok(`already patched: ${FILE}`); return; }
  info(`patching ${FILE}...`);

  const ANCHOR = "import './self-mod.js';";
  need(src, ANCHOR, FILE);

  src = rep(src, ANCHOR, ANCHOR + "\nimport './voice.js';");
  fs.writeFileSync(FILE, src);
  ok(FILE);
})();

// ── 3. src/config.ts ─────────────────────────────────────────────────────────
(function patchConfig() {
  const FILE = 'src/config.ts';
  let src = read(FILE);
  if (src.includes('TTS_MODEL')) { ok(`already patched: ${FILE}`); return; }
  info(`patching ${FILE}...`);

  if (src.includes("'TTS_URL'")) {
    // Old nanoclaw-voice install — TTS_URL/TTS_VOICE already present, just add TTS_MODEL
    const ENV_ANCHOR = "'TTS_VOICE'])";
    need(src, ENV_ANCHOR, FILE);
    src = rep(src, ENV_ANCHOR, "'TTS_VOICE', 'TTS_MODEL'])");

    const EXPORT_ANCHOR = '\nexport const TTS_VOICE = process.env.TTS_VOICE || envConfig.TTS_VOICE;';
    need(src, EXPORT_ANCHOR, FILE);
    src = rep(src, EXPORT_ANCHOR,
      EXPORT_ANCHOR +
      '\nexport const TTS_MODEL = process.env.TTS_MODEL || envConfig.TTS_MODEL;'
    );
  } else {
    // Fresh install — add all three TTS vars
    const ENV_ANCHOR = "'ONECLI_API_KEY', 'TZ'])";
    need(src, ENV_ANCHOR, FILE);
    src = rep(src, ENV_ANCHOR, "'ONECLI_API_KEY', 'TZ', 'TTS_URL', 'TTS_VOICE', 'TTS_MODEL'])");

    const EXPORT_ANCHOR = '\nexport const MAX_CONCURRENT_CONTAINERS';
    need(src, EXPORT_ANCHOR, FILE);
    src = rep(src, EXPORT_ANCHOR,
      '\nexport const TTS_URL = process.env.TTS_URL || envConfig.TTS_URL;' +
      '\nexport const TTS_VOICE = process.env.TTS_VOICE || envConfig.TTS_VOICE;' +
      '\nexport const TTS_MODEL = process.env.TTS_MODEL || envConfig.TTS_MODEL;' +
      '\nexport const MAX_CONCURRENT_CONTAINERS'
    );
  }

  fs.writeFileSync(FILE, src);
  ok(FILE);
})();

// ── 4. src/container-runner.ts ────────────────────────────────────────────────
(function patchRunner() {
  const FILE = 'src/container-runner.ts';
  let src = read(FILE);
  if (src.includes('TTS_MODEL')) { ok(`already patched: ${FILE}`); return; }
  info(`patching ${FILE}...`);

  if (src.includes('TTS_URL')) {
    // Old nanoclaw-voice install — just add TTS_MODEL
    const IMPORT_ANCHOR = "  TTS_VOICE,\n} from './config.js';";
    need(src, IMPORT_ANCHOR, FILE);
    src = rep(src, IMPORT_ANCHOR, "  TTS_VOICE,\n  TTS_MODEL,\n} from './config.js';");

    const ARGS_ANCHOR = "  if (TTS_VOICE) args.push('-e', `TTS_VOICE=${TTS_VOICE}`);";
    need(src, ARGS_ANCHOR, FILE);
    src = rep(src, ARGS_ANCHOR,
      ARGS_ANCHOR + "\n  if (TTS_MODEL) args.push('-e', `TTS_MODEL=${TTS_MODEL}`);"
    );
  } else {
    // Fresh install — add all TTS vars
    const IMPORT_ANCHOR = "  TIMEZONE,\n} from './config.js';";
    need(src, IMPORT_ANCHOR, FILE);
    src = rep(src, IMPORT_ANCHOR, "  TIMEZONE,\n  TTS_URL,\n  TTS_VOICE,\n  TTS_MODEL,\n} from './config.js';");

    const ARGS_ANCHOR = "  args.push('-e', `TZ=${TIMEZONE}`);";
    need(src, ARGS_ANCHOR, FILE);
    src = rep(src, ARGS_ANCHOR,
      "  args.push('-e', `TZ=${TIMEZONE}`);\n\n" +
      "  // Voice TTS — forward so the speak MCP tool can reach the local Kokoro sidecar.\n" +
      "  if (TTS_URL) args.push('-e', `TTS_URL=${TTS_URL}`);\n" +
      "  if (TTS_VOICE) args.push('-e', `TTS_VOICE=${TTS_VOICE}`);\n" +
      "  if (TTS_MODEL) args.push('-e', `TTS_MODEL=${TTS_MODEL}`);"
    );
  }

  fs.writeFileSync(FILE, src);
  ok(FILE);
})();

console.log('');

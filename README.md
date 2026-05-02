# nanoclaw-voice

Voice support for [NanoClaw](https://github.com/nanoclaw) — one command adds full STT + TTS to your agent.

- **STT**: Incoming WhatsApp voice notes are automatically transcribed by a local [Whisper](https://github.com/openai/whisper) sidecar before reaching the agent. No API key needed.
- **TTS**: Agents reply with natural-sounding audio via a local [Kokoro](https://github.com/remsky/kokoro-fastapi) sidecar. No API key needed.

Everything runs locally on your machine.

## Install

From your `nanoclaw-v2` directory:

```bash
bash <(curl -fsSL https://raw.githubusercontent.com/deBilla/nanoclaw-voice/main/install.sh)
```

That's it. The script:
1. Copies the voice MCP tool into your agent container
2. Patches WhatsApp adapter to auto-transcribe voice notes
3. Wires Kokoro TTS into the agent environment
4. Starts Whisper + Kokoro as Docker sidecars
5. Rebuilds and restarts NanoClaw

## How it works

```
User sends voice note
  → WhatsApp adapter downloads audio
  → Host sends to Whisper (:9000) → transcript
  → Agent receives: [Voice]: what the user said
  → Agent calls speak({ text: "reply" })
  → voice.ts sends text to Kokoro (:9001) → MP3
  → WhatsApp delivers audio message back to user
```

## Voices

Change `TTS_VOICE` in your `.env` and restart NanoClaw:

| Voice | Style |
|-------|-------|
| `af_heart` | American female, warm (default) |
| `af_bella` | American female, professional |
| `af_nicole` | American female, soft |
| `am_adam` | American male |
| `am_michael` | American male, deep |
| `bf_emma` | British female |
| `bm_george` | British male |

## Whisper model size

Edit `docker-compose.voice.yml` and change `ASR_MODEL`:

| Model | Size | Speed | Accuracy |
|-------|------|-------|----------|
| `tiny` | 75 MB | Fastest | Good |
| `base` | 140 MB | Fast | Better (default) |
| `small` | 460 MB | Medium | Great |
| `medium` | 1.5 GB | Slow | Excellent |

## Requirements

- NanoClaw v2
- Docker
- The WhatsApp channel (`/add-whatsapp`)

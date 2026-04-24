# WhisperPoC

Minimální macOS SwiftUI aplikace pro ověření, že [whisper.cpp](https://github.com/ggerganov/whisper.cpp) funguje jako lokální náhrada OpenAI Whisper API pro speech-to-text.

Tahle appka **není produkt** — je to proof of concept před integrací lokálního režimu do [Blábota](https://github.com/jaromistr/blabot).

## Co to dělá

1. Nahraje audio z mikrofonu (16 kHz mono WAV, in-memory)
2. Pošle ho multipart POSTem na `http://localhost:8080/inference` (whisper.cpp server)
3. Zobrazí přepis

Žádný menu bar, žádný global shortcut, žádné auto-paste, žádné LLM čištění. Čistě test lokálního STT flow.

## Požadavky

- macOS 14 (Sonoma) nebo novější
- Xcode 15 nebo novější (pro build)
- Apple Silicon doporučeno (Metal akcelerace)

## Setup whisper.cpp serveru

```bash
# 1. Instalace
brew install whisper-cpp

# 2. Stažení modelu — large-v3-turbo má nejlepší kvalitu × rychlost
mkdir -p ~/whisper-models
curl -L -o ~/whisper-models/ggml-large-v3-turbo.bin \
  https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-large-v3-turbo.bin

# 3. Spuštění serveru (nech běžet v samostatném terminálu)
whisper-server \
  --host 127.0.0.1 \
  --port 8080 \
  --model ~/whisper-models/ggml-large-v3-turbo.bin \
  --language cs

# 4. Sanity check
curl http://localhost:8080/health
# Očekávaný výstup: 200 OK
```

Menší modely (pro slabší hardware nebo méně místa):

| Model | Velikost | RAM | Kvalita češtiny |
|---|---|---|---|
| `ggml-small.bin` | 466 MB | ~1 GB | Solidní |
| `ggml-medium.bin` | 1.5 GB | ~2.6 GB | Dobrá |
| `ggml-large-v3-turbo.bin` ⭐ | 1.6 GB | ~2 GB | Nejlepší |

## Build & spuštění

```bash
git clone https://github.com/jaromistr/whisper-poc.git
cd whisper-poc
open WhisperPoC.xcodeproj
```

V Xcode:

1. **Signing & Capabilities** → vyber svůj Apple ID team
2. `⌘R` → appka se spustí
3. První spuštění → macOS požádá o mikrofon → **Allow**

## Použití

1. Ujisti se, že whisper-server běží (viz výše). Indikátor v appce vpravo nahoře má být zelený — pokud ne, klikni **Test**.
2. **Start Recording** (nebo mezerník)
3. Mluv 3–10 sekund
4. **Stop & Transcribe**
5. Do ~2–5 sekund se v output poli objeví přepis

## Poznámka k API kompatibilitě

whisper.cpp server **není** 1:1 drop-in náhrada OpenAI Whisper API:

- URL cesta: `/inference` (ne `/v1/audio/transcriptions`)
- Nepoužívá parametr `model` (model je nastavený při spuštění serveru)
- Parametry `temperature`, `response_format`, `language`, `prompt` fungují stejně

Kvůli tomu se při integraci do Blábota nebude dát pouze přehodit base URL — bude potřeba přepínač cloud vs. local v klientovi.

## Status

Proof of concept. **Přepis funguje** a kvalita `large-v3-turbo` je srovnatelná s OpenAI Whisper API. Integrace do [Blábota](https://github.com/jaromistr/blabot) jako "lokální režim" je naplánovaná.

## Licence

MIT — viz [LICENSE](LICENSE).

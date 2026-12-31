#!/usr/bin/env bash
# Download the essential models (Hy-MT2 1.8B Q4, TinyASR vi + en packs, VietTiny-TTS + 24 voices)
# into the app's data directory. The app can also download everything from its Models drawer.
set -euo pipefail

DATA="${BAMBOO_DATA_DIR:-$HOME/Library/Application Support/com.bamboo.livetranslation}"
M="$DATA/models"
HF="https://huggingface.co"

dl() {
  local url="$1" out="$2"
  mkdir -p "$(dirname "$out")"
  if [ -s "$out" ]; then
    echo "  ✓ $(basename "$out")"
    return 0
  fi
  echo "  ↓ $out"
  curl -sSL --fail --retry 5 --retry-delay 2 -C - -o "$out" "$url"
}

echo "==> Dịch: Hy-MT2-1.8B Q4_K_M (~1.08 GB)"
dl "$HF/tencent/Hy-MT2-1.8B-GGUF/resolve/main/Hy-MT2-1.8B-Q4_K_M.gguf?download=true" "$M/mt/Hy-MT2-1.8B-Q4_K_M.gguf"

echo "==> Nhận dạng: TinyASR (vi, en-es-it-pt, VAD, TinyPar, TinyLID)"
for f in vi.tzf.gz en-es-it-pt.tzf.gz silero_vad.onnx.gz tinypar.tpar.gz tinylid.bin.gz; do
  dl "$HF/TelegramMessenger/TinyASR/resolve/main/models/$f?download=true" "$M/asr/$f"
done

echo "==> Phân biệt người nói: 3D-Speaker CAM++ (~27 MB)"
dl "$HF/csukuangfj/speaker-embedding-models/resolve/main/3dspeaker_speech_campplus_sv_zh_en_16k-common_advanced.onnx?download=true" "$M/asr/speaker-embedding.onnx"

echo "==> Giọng đọc: VietTiny-TTS + 24 giọng"
for f in \
  models/viettiny/viettiny_int8.onnx \
  models/viettiny/viettiny_rhythm.onnx \
  models/viettiny/vocab.json \
  web/g2p.js \
  web/lexicon.txt.gz \
  web/letters.onnx \
  examples/native/bridge.js; do
  dl "$HF/quzanh1130/VietTiny-TTS/resolve/main/$f?download=true" "$M/tts/$f"
done

VOICES="truc_ly ngoc_huyen hai_dang adam_bua thien_minh mai_anh thien_tam_duc minh_duc pham_tuyen xuan_vinh thanh_binh ngoc_linh doan_trang quynh_anh quoc_tuan quang_son ngoc_tran thai_son thuc_doan thuy_dung minh_triet my_duyen duc_tri kim_thanh"
for v in $VOICES; do
  dl "$HF/quzanh1130/VietTiny-TTS/resolve/main/models/viettiny/voices/$v.bin?download=true" "$M/tts/models/viettiny/voices/$v.bin"
  dl "$HF/quzanh1130/VietTiny-TTS/resolve/main/models/viettiny/voices/en/$v.bin?download=true" "$M/tts/models/viettiny/voices/en/$v.bin"
done

echo "Xong. Model nằm tại: $M"

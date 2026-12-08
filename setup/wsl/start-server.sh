#!/usr/bin/env bash
# Запускает движок замены тела (JoyAI-Video-Edit) для одной RTX 5090. Работает внутри WSL2,
# вызывается из Windows (start.ps1). Руками запускать не нужно.
#   start-server.sh <порт> [файл пульса]
# Пока Windows обновляет файл пульса, движок работает. Две минуты без изменений - выключается сам,
# чтобы не держать видеопамять, если окно закрыли крестиком.
set -euo pipefail

PORT="${1:-8790}"
BEAT="${2:-}"
ROOT="/opt/aistream"
REPO="$ROOT/JoyAI-Video-Edit"
BIN="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CKPT="$ROOT/checkpoints"
CACHE="$ROOT/cache"

export PATH="$ROOT/env/bin:/usr/local/bin:/usr/bin:/bin:/usr/lib/wsl/lib"
export PYTHONUNBUFFERED=1
export PYTHONPATH="$REPO/deploy"
export HF_HUB_OFFLINE=1

# Кэш на диске: долгая подготовка под видеокарту нужна только в первый раз.
export TORCHINDUCTOR_CACHE_DIR="$CACHE/torchinductor"
export TRITON_CACHE_DIR="$CACHE/triton"
export CUDA_CACHE_PATH="$CACHE/nv_compute"
export CUDA_CACHE_MAXSIZE=4294967296
export TORCHINDUCTOR_FX_GRAPH_CACHE=1
export PYTORCH_CUDA_ALLOC_CONF="expandable_segments:True"
mkdir -p "$TORCHINDUCTOR_CACHE_DIR" "$TRITON_CACHE_DIR" "$CUDA_CACHE_PATH"

# Настройки из официального руководства JoyAI для RTX 5090.
export JOYOMNI_FP8_IMG=1 JOYOMNI_FP8_TXT=1 JOYOMNI_CUDA_GRAPH=1
export JOYOMNI_FA4_ATTN=0 JOYOMNI_SAGE_ATTN=1 JOYOMNI_FP8_FAST_ACCUM=1
export JOYOMNI_LOW_VRAM=1 JOYOMNI_PE_BACKEND=none
# Не держать вторую копию текстовой модели в закреплённой памяти: экономит около 15 ГБ.
export JOYOMNI_TE_PIN=0

# Запускаем сервер напрямую, а не через run_server.sh проекта: тот включает запись всего видео
# с камеры на диск (--record-dir) и открывает сервер всей локальной сети (0.0.0.0).
python "$BIN/serve.py" \
  --dit-ckpt "$CKPT/JoyAI-Video-Edit/dit/joyai_video_edit_dit_1101_face++.pth" \
  --vae-ckpt "$CKPT/JoyAI-Video-Edit/vae" \
  --text-encoder-ckpt "$CKPT/MiMo-VL-7B-RL-2508" \
  --device cuda:0 \
  --vae-encode-device cuda:0 --vae-decode-device cuda:0 \
  --vae-pseudo-device cuda:0 --postprocess-device cuda:0 \
  --width 840 --height 480 --fps 24 \
  --pe-backend none \
  --session-init-timeout-s 900 --push-frame-timeout-s 60 \
  --host 127.0.0.1 --port "$PORT" &
SERVER=$!
trap 'kill "$SERVER" 2>/dev/null || true' EXIT INT TERM HUP

last=""
same=0
while kill -0 "$SERVER" 2>/dev/null; do
    sleep 10
    [ -n "$BEAT" ] || continue
    now="$(stat -c %Y "$BEAT" 2>/dev/null || echo none)"
    if [ "$now" = "$last" ]; then same=$((same + 1)); else same=0; last="$now"; fi
    if [ "$same" -ge 12 ]; then
        echo "[aistream] no heartbeat from Windows for two minutes, shutting down"
        kill "$SERVER" 2>/dev/null || true
        break
    fi
done
wait "$SERVER" || true

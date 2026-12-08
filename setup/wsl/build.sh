#!/usr/bin/env bash
# Ставит движок замены тела (JoyAI-Video-Edit) внутри WSL2. Вызывается мастером установки
# (08-body.ps1), руками запускать не нужно. Следует официальному руководству JoyAI для RTX 5090,
# все версии закреплены. Повторный запуск пропускает готовое.
#
# Переменные для проверки в GitHub Actions (там нет видеокарты и незачем качать 50 ГБ):
#   AIS_SKIP_GPU=1      не требовать видеокарту
#   AIS_SKIP_WEIGHTS=1  не качать модели
#   AIS_WHEELS_OUT=dir  сложить собранные колёса в эту папку
set -euo pipefail

ROOT="/opt/aistream"
REPO="$ROOT/JoyAI-Video-Edit"
CKPT="$ROOT/checkpoints"
STAMPS="$ROOT/stamps"
CONDA="/opt/miniforge"
ENVDIR="$ROOT/env"
BIN="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TMP="$ROOT/tmp"

JOYAI_SHA="079ac87bd753"
SAGE_SHA="d1a57a546c3d395b1ffcbeecc66d81db76f3b4b5"
CUTLASS_SHA="dcf215af"
CUDA_ARCH="120a"                 # RTX 50 (Blackwell)
DIT_FILE="dit/joyai_video_edit_dit_1101_face++.pth"
LOADER_URL="https://raw.githubusercontent.com/hiroki-abe-58/ComfyUI-JoyAI-Video-Edit/3865c943e6ed4423559b7248f9ee4d934d03e6d9/runtime/joyai_lowram/dit_loader.py"
LOADER_SHA="481e5e0f683715185f7e625d379751fb359057a4379a642e92bdd05ebfa8bc97"
BUILD_ID="1"                     # увеличить, чтобы у всех пересобралось заново

mkdir -p "$ROOT" "$STAMPS" "$CKPT" "$TMP"
export PATH="$ENVDIR/bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin:/usr/lib/wsl/lib"
export PIP_DISABLE_PIP_VERSION_CHECK=1 PIP_DEFAULT_TIMEOUT=60 PIP_RETRIES=10 PIP_ROOT_USER_ACTION=ignore
export DEBIAN_FRONTEND=noninteractive
rm -f "$STAMPS/BUILD_OK"

say() { echo; echo "  >> $*"; }
have() { [ -f "$STAMPS/$1-$BUILD_ID" ]; }
mark() { touch "$STAMPS/$1-$BUILD_ID"; }
retry() {
    local n
    for n in 1 2 3 4 5; do
        "$@" && return 0
        echo "  Не получилось, попытка $((n + 1)) через 15 секунд..."
        sleep 15
    done
    "$@"
}

# --- 1. Видеокарта видна? ----------------------------------------------------
if [ "${AIS_SKIP_GPU:-0}" != 1 ]; then
    say "1 из 7. Проверяю, что видеокарта доступна"
    if ! nvidia-smi -L; then
        echo "AIS_ERROR_GPU"
        exit 40
    fi
fi

# --- 2. Системные пакеты -----------------------------------------------------
if ! have apt; then
    say "2 из 7. Служебные программы (1-3 минуты)"
    retry apt-get update -y -q
    retry apt-get install -y -q --no-install-recommends build-essential git curl ca-certificates bzip2
    mark apt
fi

# --- 3. Python 3.10 и библиотеки --------------------------------------------
if ! have env; then
    say "3 из 7. Python (2-5 минут)"
    if [ ! -x "$CONDA/bin/conda" ]; then
        retry curl -fsSL -o "$TMP/miniforge.sh" "https://github.com/conda-forge/miniforge/releases/latest/download/Miniforge3-Linux-x86_64.sh"
        rm -rf "$CONDA"
        bash "$TMP/miniforge.sh" -b -p "$CONDA" > "$TMP/miniforge.log"
        rm -f "$TMP/miniforge.sh"
    fi
    rm -rf "$ENVDIR"
    retry "$CONDA/bin/conda" create -y -q -p "$ENVDIR" python=3.10
    mark env
fi
PY="$ENVDIR/bin/python"

if ! have repo; then
    say "4 из 7. Исходники движка"
    rm -rf "$REPO"
    # --filter=blob:none: не качать всю историю с примерами видео.
    retry git clone -q --filter=blob:none https://github.com/jd-opensource/JoyAI-Video-Edit.git "$REPO"
    git -C "$REPO" checkout -q "$JOYAI_SHA"
    retry curl -fsSL -o "$TMP/dit_loader.py" "$LOADER_URL"
    echo "$LOADER_SHA  $TMP/dit_loader.py" | sha256sum -c -
    mv "$TMP/dit_loader.py" "$BIN/dit_loader.py"
    mark repo
fi
[ -f "$BIN/dit_loader.py" ] || { retry curl -fsSL -o "$BIN/dit_loader.py" "$LOADER_URL"; echo "$LOADER_SHA  $BIN/dit_loader.py" | sha256sum -c -; }

if ! have pydeps; then
    say "5 из 7. Библиотеки нейросетей (около 5 ГБ, 10-30 минут)"
    retry "$PY" -m pip install -q --upgrade pip "setuptools<81" wheel
    # constraints.txt - версии, с которыми сборка проверена. Без него через месяц может встать несовместимое.
    cons=()
    if [ -s "$BIN/constraints.txt" ]; then cons=(-c "$BIN/constraints.txt"); fi
    retry "$PY" -m pip install --progress-bar off "${cons[@]}" -r "$REPO/deploy/requirements.txt"
    retry "$PY" -m pip install -q "${cons[@]}" "huggingface_hub"
    if [ -n "${AIS_WHEELS_OUT:-}" ]; then
        "$PY" -m pip list --format=freeze | grep -viE '^(pip|setuptools|wheel)==' > "$AIS_WHEELS_OUT/constraints.txt"
    fi
    mark pydeps
fi

# --- 4. Ускорители: готовые колёса или сборка на месте -----------------------
build_accelerators() {
    # Запасной путь: 20-40 минут компиляции. Обычно не нужен, колёса лежат в наборе.
    retry "$CONDA/bin/conda" install -y -q -p "$ENVDIR" -c conda-forge \
        "cuda-nvcc=12.8" "cuda-cudart-dev=12.8" libcublas-dev libcusparse-dev libcusolver-dev
    export CUDA_HOME="$ENVDIR"
    # conda кладёт заголовки CUDA в targets/: nvcc их там находит, а обычный g++ - нет.
    export CPATH="$ENVDIR/targets/x86_64-linux/include" LIBRARY_PATH="$ENVDIR/targets/x86_64-linux/lib:$ENVDIR/lib"
    # Одна компиляция занимает до 5 ГБ памяти. Запустить больше, чем помещается, - значит упасть с кодом 137.
    local jobs cores
    jobs=$(( $(awk '/MemTotal/ {print int($2 / 1048576)}' /proc/meminfo) / 5 ))
    cores="$(nproc)"
    if [ "$jobs" -gt "$cores" ]; then jobs="$cores"; fi
    if [ "$jobs" -lt 1 ]; then jobs=1; fi
    echo "  Одновременных компиляций: $jobs"
    export MAX_JOBS="$jobs" EXT_PARALLEL=1
    local out="$TMP/wheels"
    rm -rf "$out" "$TMP/SageAttention" "$TMP/cutlass"
    mkdir -p "$out"
    retry git clone -q https://github.com/thu-ml/SageAttention.git "$TMP/SageAttention"
    git -C "$TMP/SageAttention" checkout -q "$SAGE_SHA"
    git -C "$TMP/SageAttention" apply "$REPO/deploy/sageattention-cudagraph-stream.patch"
    TORCH_CUDA_ARCH_LIST=12.0 \
        "$PY" -m pip wheel -v --no-build-isolation --no-deps -w "$out" "$TMP/SageAttention"
    retry git clone -q --filter=blob:none https://github.com/NVIDIA/cutlass.git "$TMP/cutlass"
    git -C "$TMP/cutlass" checkout -q "$CUTLASS_SHA"
    "$PY" "$BIN/prune_fp8.py" "$REPO/deploy/joyomni_ops/csrc/fp8_gemm.cu"
    JOYOMNI_OPS_CUDA_ARCHS="$CUDA_ARCH" JOYOMNI_OPS_CUTLASS_DIR="$TMP/cutlass" \
        "$PY" -m pip wheel -v --no-build-isolation --no-deps -w "$out" "$REPO/deploy/joyomni_ops"
    "$PY" -m pip install --force-reinstall --no-deps "$out"/*.whl
    if [ -n "${AIS_WHEELS_OUT:-}" ]; then mkdir -p "$AIS_WHEELS_OUT" && cp "$out"/*.whl "$AIS_WHEELS_OUT/"; fi
    rm -rf "$TMP/SageAttention" "$TMP/cutlass"
}

if ! have accel; then
    say "6 из 7. Ускорители для RTX 50"
    if ls "$BIN"/wheels/joyomni_ops-*.whl "$BIN"/wheels/sageattention-*.whl >/dev/null 2>&1 \
        && "$PY" -m pip install --force-reinstall --no-deps "$BIN"/wheels/*.whl; then
        echo "  Готовые, из набора"
    else
        echo "  Готовых нет, собираю на месте: это 20-40 минут"
        build_accelerators
    fi
    mark accel
fi

# --- 5. Модели ---------------------------------------------------------------
if [ "${AIS_SKIP_WEIGHTS:-0}" != 1 ]; then
    HF="$ENVDIR/bin/hf"
    if ! have w_dit; then
        say "7 из 7. Модели: 34 ГБ (первая из двух загрузок)"
        retry "$HF" download jdopensource/JoyAI-Video-Edit "$DIT_FILE" vae/config.json vae/diffusion_pytorch_model.safetensors \
            --local-dir "$CKPT/JoyAI-Video-Edit"
        mark w_dit
    fi
    if ! have w_text; then
        say "7 из 7. Модели: 17 ГБ (вторая из двух загрузок)"
        retry "$HF" download XiaomiMiMo/MiMo-VL-7B-RL-2508 --local-dir "$CKPT/MiMo-VL-7B-RL-2508"
        mark w_text
    fi
    size="$(stat -c %s "$CKPT/JoyAI-Video-Edit/$DIT_FILE" 2>/dev/null || echo 0)"
    if [ "$size" != 32527642399 ]; then
        echo "  Файл модели неправильного размера: $size"
        rm -f "$STAMPS/w_dit-$BUILD_ID"
        exit 41
    fi
    rm -rf "$CKPT"/*/.cache
fi

# --- 6. Проверка -------------------------------------------------------------
say "Проверяю, что всё запускается"
cd "$REPO/deploy"
PYTHONPATH="$REPO/deploy" "$PY" - <<'PYCODE'
import os

import torch

print("  torch", torch.__version__)
if os.environ.get("AIS_SKIP_GPU") != "1":
    assert torch.cuda.is_available(), "torch does not see the GPU"
    cap = torch.cuda.get_device_capability(0)
    assert cap == (12, 0), f"RTX 50 expected, got {cap}"
import joyomni_ops

assert joyomni_ops.has_fp8(), "joyomni_ops was built without FP8"
import sageattention  # noqa: F401

print("  ускорители загружаются")
PYCODE
# Настоящий запуск, но с выходом сразу после разбора настроек: модели не загружаются.
AIS_CHECK=1 bash "$BIN/start-server.sh" 8791 > "$ROOT/check.log" 2>&1 || true
if ! grep -q AIS_ARGS_OK "$ROOT/check.log"; then
    tail -20 "$ROOT/check.log"
    echo "  Сервер не запускается"
    exit 42
fi
echo "  сервер запускается"

rm -rf "$TMP"
touch "$STAMPS/BUILD_OK"
echo
echo "  BUILD_OK"

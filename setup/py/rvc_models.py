"""Скачивает базовые модели RVC с Hugging Face. Запускать из корня RVC его же Python."""
import os
import sys
import time
import zipfile

os.environ.setdefault("HF_HUB_DISABLE_XET", "1")
os.environ.setdefault("HF_HUB_DOWNLOAD_TIMEOUT", "60")
os.environ.setdefault("HF_HUB_ETAG_TIMEOUT", "30")
os.environ.setdefault("HF_HUB_DISABLE_SYMLINKS_WARNING", "1")

from huggingface_hub import hf_hub_download  # noqa: E402

REPO = "lj1995/VoiceConversionWebUI"
ATTEMPTS = 5

# (файл в репозитории, папка назначения)
FILES = [
    ("hubert_base/config.json", "assets"),
    ("hubert_base/preprocessor_config.json", "assets"),
    ("hubert_base/pytorch_model.bin", "assets"),
    ("rmvpe.pt", os.path.join("assets", "rmvpe")),
]
FILES += [
    (f"pretrained_v2/{prefix}{kind}{rate}.pth", "assets")
    for prefix in ("f0", "")
    for kind in ("G", "D")
    for rate in ("40k", "48k")
]


def fetch(name, folder):
    os.makedirs(folder, exist_ok=True)
    for number in range(1, ATTEMPTS + 1):
        try:
            hf_hub_download(repo_id=REPO, filename=name, local_dir=folder)
            print(f"  Готово: {name}", flush=True)
            return True
        except Exception as error:
            print(f"  Сбой при загрузке {name}: {type(error).__name__}: {error}", flush=True)
            if number < ATTEMPTS:
                print(f"  Попытка {number + 1} из {ATTEMPTS} через 10 секунд...", flush=True)
                time.sleep(10)
    print(f"  НЕ СКАЧАЛОСЬ: {name}", flush=True)
    return False


def main():
    ok = True
    for name, folder in FILES:
        ok = fetch(name, folder) and ok

    marker = os.path.join("logs", "mute", "0_gt_wavs", "mute40k.wav")
    if not os.path.isfile(marker):
        downloads = ".model-downloads"
        if fetch("mute.zip", downloads):
            os.makedirs("logs", exist_ok=True)
            with zipfile.ZipFile(os.path.join(downloads, "mute.zip")) as archive:
                archive.extractall("logs")
        ok = os.path.isfile(marker) and ok

    for folder in ("weights", "indices", "uvr5_weights", "pretrained"):
        os.makedirs(os.path.join("assets", folder), exist_ok=True)
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())

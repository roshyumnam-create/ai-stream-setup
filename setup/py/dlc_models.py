"""Скачивает модели Deep-Live-Cam. Запускать из корня Deep-Live-Cam его же Python.

Использует загрузчик самого проекта (modules/model_downloader.py): он умеет
докачивать файлы и проверяет их размер.
"""
import os
import sys
import time

ROOT = os.getcwd()
sys.path.insert(0, ROOT)

from modules import model_downloader as md  # noqa: E402

MODELS = [
    "inswapper_128_fp16.onnx",
    "gfpgan-1024.onnx",
    "GPEN-BFR-512.onnx",
    "GPEN-BFR-256.onnx",
]
ATTEMPTS = 5


def drop_if_broken(name, dest_dir=None):
    """Загрузчик считает файл готовым, если он не пустой. Проверим и размер."""
    path = md.local_path(name, dest_dir)
    size = md.expected_size(name)
    if os.path.isfile(path) and size and os.path.getsize(path) != size:
        print(f"  Файл {os.path.basename(path)} повреждён, скачаю заново.", flush=True)
        os.remove(path)


def attempt(title, action):
    for number in range(1, ATTEMPTS + 1):
        try:
            if action():
                print(f"  Готово: {title}", flush=True)
                return True
        except Exception as error:  # сеть может оборваться как угодно
            print(f"  Сбой: {error}", flush=True)
        if number < ATTEMPTS:
            print(f"  {title}: попытка {number + 1} из {ATTEMPTS} через 10 секунд...", flush=True)
            time.sleep(10)
    print(f"  НЕ СКАЧАЛОСЬ: {title}", flush=True)
    return False


def main():
    ok = True
    for name in MODELS:
        drop_if_broken(name)
        ok = attempt(name, lambda n=name: md.ensure_model(n) is not None) and ok

    pack_dir = os.path.join(os.path.expanduser("~"), ".insightface", "models", "buffalo_l")
    for member in [n for n in md.MODEL_SIZES if n.startswith("buffalo_l/")]:
        drop_if_broken(member, pack_dir)
    ok = attempt("buffalo_l (поиск лица)", lambda: md.ensure_insightface_pack("buffalo_l")) and ok

    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())

"""Запускает сервер JoyAI-Video-Edit с экономной загрузкой модели. Работает внутри WSL2.

Обычный загрузчик сначала собирает 16-миллиардную модель целиком в оперативной памяти и на
компьютере с 64 ГБ в неё не помещается. Вместо него подставляется load_dit_streamed из
hiroki-abe-58/ComfyUI-JoyAI-Video-Edit (Apache 2.0): те же веса и то же сжатие FP8, но блок за
блоком сразу на видеокарту. Файл dit_loader.py скачивает build.sh (версия закреплена).
"""
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
DEPLOY = os.environ.get("AIS_DEPLOY", "/opt/aistream/JoyAI-Video-Edit/deploy")
sys.path.insert(0, HERE)
sys.path.insert(0, DEPLOY)
os.chdir(DEPLOY)

import xvideo.models.models as models  # noqa: E402

try:
    from dit_loader import load_dit_streamed
except ImportError as error:
    load_dit_streamed = None
    print(f"[aistream] dit_loader is missing, using the stock loader: {error}", flush=True)

if load_dit_streamed is not None:
    stock_load_dit = models.load_dit

    def load_dit(cfg, device):
        try:
            return load_dit_streamed(cfg, device)
        except Exception as error:  # лучше медленно, чем никак
            print(f"[aistream] streamed load failed ({type(error).__name__}: {error}); using the stock loader", flush=True)
            import gc

            import torch

            gc.collect()
            torch.cuda.empty_cache()
            return stock_load_dit(cfg, device)

    # Подменить нужно до импорта сервера: он запоминает функцию при импорте.
    models.load_dit = load_dit

from xvideo.serving import serve_joyomni_streaming as server  # noqa: E402

if __name__ == "__main__":
    if os.environ.get("AIS_CHECK") == "1":
        # Проверка из build.sh: все библиотеки загрузились, сервер понял все свои настройки - и хватит.
        import argparse

        parse_args = argparse.ArgumentParser.parse_args

        def parse_and_stop(self, *args, **kwargs):
            parse_args(self, *args, **kwargs)
            print("AIS_ARGS_OK", flush=True)
            sys.exit(0)

        argparse.ArgumentParser.parse_args = parse_and_stop
    server.main()

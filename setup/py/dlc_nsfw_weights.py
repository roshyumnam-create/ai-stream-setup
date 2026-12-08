"""Заранее скачивает веса NSFW-фильтра, чтобы он не ждал загрузки при первом использовании."""
import importlib.util
import os
import sys

if "KERAS_BACKEND" not in os.environ and importlib.util.find_spec("torch") is not None:
    os.environ["KERAS_BACKEND"] = "torch"

try:
    import opennsfw2

    opennsfw2.make_open_nsfw_model()
except Exception as error:
    print(f"  {type(error).__name__}: {error}", flush=True)
    sys.exit(1)
sys.exit(0)

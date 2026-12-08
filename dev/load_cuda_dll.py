"""Загружает CUDA-часть onnxruntime. Видеокарта не нужна: проверяется, что найдены все DLL и функции в них."""
import ctypes
import glob
import os
import sys

site = os.path.join(sys.prefix, "Lib", "site-packages")
for path in [os.path.join(site, "torch", "lib")] + glob.glob(os.path.join(site, "nvidia", "*", "bin")):
    os.environ["PATH"] = path + os.pathsep + os.environ["PATH"]
    os.add_dll_directory(path)

import torch  # noqa: E402
import onnxruntime as ort  # noqa: E402

print("torch", torch.__version__, "cuDNN", torch.backends.cudnn.version(), "onnxruntime", ort.__version__)
folder = os.path.join(os.path.dirname(ort.__file__), "capi")
for name in ("onnxruntime_providers_shared.dll", "onnxruntime_providers_cuda.dll"):
    ctypes.WinDLL(os.path.join(folder, name))
    print("OK", name)

"""Проверяет, что onnxruntime в окружении Deep-Live-Cam реально считает на видеокарте.

Повторяет то, что делает run.py: так же добавляет папки с DLL и так же сначала
импортирует torch. Модель содержит свёртку (Conv), потому что именно для неё нужна
cuDNN: на модели без свёртки сломанная cuDNN осталась бы незамеченной.
"""
import json
import os
import sys
import time

result = {"version": "", "providers": [], "cuda": False, "ran": False, "seconds": 0.0, "error": ""}


def add_dll_dirs():
    site = os.path.join(sys.prefix, "Lib", "site-packages")
    dirs = [os.path.join(site, "torch", "lib")]
    nvidia = os.path.join(site, "nvidia")
    if os.path.isdir(nvidia):
        dirs += [os.path.join(nvidia, name, "bin") for name in os.listdir(nvidia)]
    for path in dirs:
        if os.path.isdir(path):
            os.environ["PATH"] = path + os.pathsep + os.environ.get("PATH", "")
            os.add_dll_directory(path)


def build_model():
    import numpy as np
    from onnx import TensorProto, helper, numpy_helper

    rng = np.random.default_rng(0)
    weight = numpy_helper.from_array(rng.standard_normal((8, 3, 3, 3)).astype(np.float32), "w")
    graph = helper.make_graph(
        [
            helper.make_node("Conv", ["x", "w"], ["c"], kernel_shape=[3, 3], pads=[1, 1, 1, 1]),
            helper.make_node("Relu", ["c"], ["y"]),
        ],
        "tiny",
        [helper.make_tensor_value_info("x", TensorProto.FLOAT, [1, 3, 64, 64])],
        [helper.make_tensor_value_info("y", TensorProto.FLOAT, [1, 8, 64, 64])],
        [weight],
    )
    model = helper.make_model(graph, opset_imports=[helper.make_opsetid("", 17)])
    model.ir_version = 9
    return model.SerializeToString()


try:
    add_dll_dirs()
    import torch  # noqa: F401  (порядок важен: как в run.py)
    import numpy as np
    import onnxruntime as ort

    result["version"] = ort.__version__
    started = time.time()
    # enable_fallback=0: если видеокарта недоступна, нужна честная ошибка, а не тихий переход на процессор.
    session = ort.InferenceSession(build_model(), providers=["CUDAExecutionProvider"], enable_fallback=0)
    result["providers"] = session.get_providers()
    result["cuda"] = "CUDAExecutionProvider" in result["providers"]
    out = session.run(None, {"x": np.ones((1, 3, 64, 64), dtype=np.float32)})[0]
    result["ran"] = bool(np.isfinite(out).all())
    result["seconds"] = round(time.time() - started, 1)
except Exception as error:
    result["error"] = f"{type(error).__name__}: {error}"
print("AIS_JSON:" + json.dumps(result))
sys.exit(0)

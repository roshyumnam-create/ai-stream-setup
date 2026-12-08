"""Печатает одной строкой JSON: видит ли torch видеокарту и какого она поколения."""
import json
import sys

result = {"version": "", "cuda": False, "capability": "", "name": "", "works": False, "error": ""}
try:
    import torch

    result["version"] = torch.__version__
    result["cuda"] = bool(torch.cuda.is_available())
    if result["cuda"]:
        result["capability"] = "%d.%d" % torch.cuda.get_device_capability(0)
        result["name"] = torch.cuda.get_device_name(0)
        # Настоящее вычисление: если сборка torch не знает эту видеокарту, упадёт здесь.
        x = torch.randn(256, 256, device="cuda")
        result["works"] = bool(torch.isfinite((x @ x).sum()).item())
except Exception as error:
    result["error"] = f"{type(error).__name__}: {error}"
print("AIS_JSON:" + json.dumps(result))
sys.exit(0)

"""Печатает камеры Windows одной строкой JSON, в том же порядке, что и Deep-Live-Cam (DirectShow)."""
import json
import sys

result = {"cameras": [], "error": ""}
try:
    from pygrabber.dshow_graph import FilterGraph

    result["cameras"] = list(FilterGraph().get_input_devices())
except Exception as error:
    result["error"] = f"{type(error).__name__}: {error}"
print("AIS_JSON:" + json.dumps(result))
sys.exit(0)

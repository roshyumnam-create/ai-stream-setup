"""Проверяет, что мост замены тела не пропускает непроверенные кадры и настоящую картинку с камеры.

Запуск из окружения с cv2, numpy, pillow, opennsfw2, keras, torch, websockets:
    python dev/test_bridge.py setup/py/body_bridge.py
"""
import importlib.util
import json
import os
import subprocess
import sys
import tempfile
import time

P = sys.argv[1]
spec = importlib.util.spec_from_file_location("bridge", P)
b = importlib.util.module_from_spec(spec)
spec.loader.exec_module(b)
import cv2
import numpy as np

fails = 0


def check(name, ok):
    global fails
    fails += not ok
    print(("  ok   " if ok else "  FAIL ") + name)


def jpeg(value):
    return cv2.imencode(".jpg", np.full((b.HEIGHT, b.WIDTH, 3), value, np.uint8))[1].tobytes()


class Sink:
    def __init__(self):
        self.frames = []

    def push(self, f):
        self.frames.append(f)


class Safe:
    def unsafe(self, f):
        return False


class Unsafe:
    def unsafe(self, f):
        return True


class Broken:
    def unsafe(self, f):
        raise RuntimeError("model died")


def run_gate(checker, n=8):
    sink = Sink()
    g = b.Gate(checker, sink)
    for _ in range(n):
        g.put(jpeg(200))
    g.start()
    time.sleep(0.8)
    return g, sink


g, s = run_gate(Safe())
check("safe frames pass through", len(s.frames) == 8 and all(f.mean() > 190 for f in s.frames))
g, s = run_gate(Unsafe())
check("unsafe batch is fully hidden", len(s.frames) == 8 and all(f is g.hidden for f in s.frames))
g, s = run_gate(Broken())
check("crashing checker hides everything (fail closed)", len(s.frames) == 8 and all(f is g.hidden for f in s.frames))

g, s = run_gate(Unsafe())
g.checker = Safe()
g.put(jpeg(200))
time.sleep(0.5)
check("frames stay hidden during the hold time", s.frames[-1] is g.hidden)
time.sleep(b.NSFW_HOLD_S)
g.put(jpeg(200))
time.sleep(0.5)
check("picture returns after the hold time", s.frames[-1].mean() > 190)

out = []
pl = b.Player(lambda f: out.append(f), "")
pl.start()
time.sleep(0.5)
check("before the first frame only the slate is shown", out and all(f is pl.waiting for f in out))
for v in range(16):
    pl.push(np.full((b.HEIGHT, b.WIDTH, 3), 100 + v, np.uint8))
t0, n0 = time.time(), len(out)
time.sleep(1.0)
check(f"output is paced at 24 fps ({len(out) - n0})", 22 <= len(out) - n0 <= 26)
vals = [int(f.mean()) for f in out[n0:] if f is not pl.waiting]
check("a burst of 16 frames is spread out, in order", vals == sorted(vals) and len(set(vals)) == 16)
time.sleep(b.STALE_S + 0.6)
check("stale picture is replaced by the slate, never by the camera", out[-1] is pl.waiting)
for v in range(60):
    pl.push(np.full((b.HEIGHT, b.WIDTH, 3), 50, np.uint8))
check("the queue cannot grow without limit", len(pl.queue) <= b.QUEUE_MAX)

m = b.start_message({"prompt": "x"}, "id")
check("detection_mode is one the server accepts", m["detection_mode"] in ("off", "near", "full"))
check("video size suits the engine (multiples of 24)", m["width"] % 24 == 0 and m["height"] % 24 == 0)
f = b.crop_resize(np.zeros((720, 1280, 3), np.uint8))
check("camera frame is cropped to the engine size", f.shape == (b.HEIGHT, b.WIDTH, 3))

# no opennsfw2 -> must refuse to start
cfg = os.path.join(tempfile.mkdtemp(), "nochecker.json")
json.dump({"url": "ws://127.0.0.1:1/ws", "camera_index": 0, "prompt": "x", "ready_flag": ""}, open(cfg, "w"))
stub = os.path.join(os.path.dirname(cfg), "stub")
os.makedirs(stub, exist_ok=True)
open(os.path.join(stub, "opennsfw2.py"), "w").write("raise ImportError('gone')\n")
r = subprocess.run([sys.executable, P, "--config", cfg, "--self-test", "3"], env={**os.environ, "PYTHONPATH": stub, "PYTHONUTF8": "1"}, capture_output=True, text=True, encoding="utf-8")
check(f"without the content check the bridge refuses to start (exit {r.returncode})", r.returncode == b.EXIT_NSFW)
print("FAILS", fails)
sys.stdout.flush()
os._exit(fails)

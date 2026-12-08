"""Мост замены тела: камера -> движок JoyAI -> проверка содержимого -> OBS Virtual Camera.

Дальше "OBS Virtual Camera" выбирают камерой в Deep-Live-Cam, и лицо меняется уже поверх
нового тела. Запускать из окружения Deep-Live-Cam (к нему добавлены websockets и pyvirtualcam).

Два правила, которые здесь нельзя ослаблять:
  1. Настоящая картинка с камеры НИКОГДА не попадает на выход. Нет готового кадра - показываем заставку.
  2. У JoyAI нет своего NSFW-фильтра, поэтому каждая пачка кадров проверяется ДО показа.
     Если проверка не загрузилась или сломалась, кадры закрыты заставкой (а не пропущены).
"""
import argparse
import asyncio
import base64
import collections
import json
import os
import queue
import sys
import threading
import time
import uuid

# Мосту видеокарта не нужна: вся видеопамять остаётся движку тела и замене лица.
os.environ["CUDA_VISIBLE_DEVICES"] = "-1"
os.environ["KERAS_BACKEND"] = "torch"

import cv2  # noqa: E402
import numpy as np  # noqa: E402

WIDTH, HEIGHT, FPS = 840, 480, 24   # размер, на который движок рассчитан на RTX 5090
NSFW_MAX_PROB = 0.85                # тот же порог, что в Deep-Live-Cam
NSFW_HOLD_S = 2.0                   # сколько держать заставку после срабатывания
BATCH_MAX = 8                       # движок отдаёт кадры пачками по 8
STALE_S = 4.0                       # сколько держать последний кадр, если новых нет
QUEUE_MAX, QUEUE_TRIM = 30, 12      # если отстали, выбрасываем старые кадры
PREFILL = 5                         # запас кадров перед началом показа, чтобы не дёргалось

EXIT_CAMERA, EXIT_VCAM, EXIT_NSFW, EXIT_SERVER = 3, 4, 5, 6


def log(text):
    print(f"[мост] {text}", flush=True)


def read_json(path):
    with open(path, "r", encoding="utf-8-sig") as file:
        return json.load(file)


def slate(text):
    """Заставка с русским текстом."""
    from PIL import Image, ImageDraw, ImageFont

    image = Image.new("RGB", (WIDTH, HEIGHT), (24, 26, 32))
    draw = ImageDraw.Draw(image)
    try:
        font = ImageFont.truetype("segoeui.ttf", 34)
    except OSError:
        font = ImageFont.load_default()
    box = draw.textbbox((0, 0), text, font=font)
    draw.text(((WIDTH - box[2]) / 2, (HEIGHT - box[3]) / 2), text, font=font, fill=(215, 218, 226))
    return cv2.cvtColor(np.asarray(image), cv2.COLOR_RGB2BGR)


def crop_resize(frame):
    """Обрезает по центру до нужных пропорций и уменьшает. Так лицо не растягивается."""
    h, w = frame.shape[:2]
    target = WIDTH / HEIGHT
    if w / h > target:
        nw = int(h * target)
        x = (w - nw) // 2
        frame = frame[:, x:x + nw]
    else:
        nh = int(w / target)
        y = (h - nh) // 2
        frame = frame[y:y + nh]
    return cv2.resize(frame, (WIDTH, HEIGHT), interpolation=cv2.INTER_AREA)


# --- Камера ------------------------------------------------------------------


class Camera(threading.Thread):
    """Читает камеру в отдельном потоке; остальным нужен только самый свежий кадр."""

    def __init__(self, index):
        super().__init__(daemon=True)
        self.index = index
        self.frame = None
        self.ready = threading.Event()
        self.failed = False

    def _open(self):
        # Номер камеры взят из списка DirectShow, поэтому и открываем через DirectShow.
        params = [cv2.CAP_PROP_FOURCC, cv2.VideoWriter_fourcc(*"MJPG"),
                  cv2.CAP_PROP_FRAME_WIDTH, 1280, cv2.CAP_PROP_FRAME_HEIGHT, 720, cv2.CAP_PROP_FPS, 30]
        for extra in (params, []):
            cap = cv2.VideoCapture(self.index, cv2.CAP_DSHOW, extra)
            if cap.isOpened() and cap.read()[0]:
                return cap
            cap.release()
        return None

    def run(self):
        misses = 0
        while misses < 5:
            cap = self._open()
            if cap is None:
                misses += 1
                time.sleep(1)
                continue
            misses = 0
            bad = 0
            while bad < 60:
                ok, frame = cap.read()
                if not ok:
                    bad += 1
                    time.sleep(0.03)
                    continue
                bad = 0
                self.frame = crop_resize(frame)
                self.ready.set()
            cap.release()
            log("камера перестала отвечать, подключаюсь заново")
        self.failed = True
        self.ready.set()


class FakeCamera:
    """Для самопроверки: движущийся узор вместо камеры."""

    failed = False

    @property
    def frame(self):
        image = np.full((HEIGHT, WIDTH, 3), 90, np.uint8)
        x = int(time.time() * 120) % WIDTH
        cv2.circle(image, (x, HEIGHT // 2), 70, (60, 140, 220), -1)
        return image


# --- Проверка содержимого ----------------------------------------------------


class Checker:
    def __init__(self):
        import opennsfw2

        self._lib = opennsfw2
        self._model = opennsfw2.make_open_nsfw_model()
        self.unsafe(slate("self-test"))  # если модель сломана, лучше узнать сейчас

    def unsafe(self, bgr):
        from PIL import Image

        image = self._lib.preprocess_image(
            Image.fromarray(cv2.cvtColor(bgr, cv2.COLOR_BGR2RGB)), self._lib.Preprocessing.YAHOO)
        return float(self._model.predict(np.expand_dims(image, 0), verbose=0)[0][1]) > NSFW_MAX_PROB


class Gate(threading.Thread):
    """Пропускает кадры на показ только пачками и только после проверки."""

    def __init__(self, checker, player):
        super().__init__(daemon=True)
        self.checker, self.player = checker, player
        self.inbox = queue.Queue(maxsize=96)
        self.hidden = slate("Кадр скрыт")
        self.blocked_until = 0.0
        self.trips = 0

    def put(self, jpeg):
        try:
            self.inbox.put_nowait(jpeg)
        except queue.Full:
            pass

    def run(self):
        while True:
            batch = [self.inbox.get()]
            while len(batch) < BATCH_MAX:
                try:
                    batch.append(self.inbox.get(timeout=0.03))
                except queue.Empty:
                    break
            frames = [cv2.imdecode(np.frombuffer(j, np.uint8), cv2.IMREAD_COLOR) for j in batch]
            frames = [f for f in frames if f is not None]
            if not frames:
                continue
            try:
                bad = self.checker.unsafe(frames[len(frames) // 2])
            except Exception as error:
                log(f"проверка содержимого дала сбой, кадры закрыты: {error}")
                bad = True
            if bad:
                self.trips += 1
                self.blocked_until = time.monotonic() + NSFW_HOLD_S
                if self.trips <= 3 or self.trips % 20 == 0:
                    log("сработала проверка содержимого: кадр скрыт")
            hide = time.monotonic() < self.blocked_until
            for frame in frames:
                self.player.push(self.hidden if hide else frame)


# --- Вывод -------------------------------------------------------------------


class Player(threading.Thread):
    """Движок отдаёт кадры пачками, а показывать их надо ровно, 24 раза в секунду."""

    def __init__(self, output, ready_flag):
        super().__init__(daemon=True)
        self.output, self.ready_flag = output, ready_flag
        self.waiting = slate("Подождите, персонаж готовится")
        self.queue = collections.deque()
        self.lock = threading.Lock()
        self.shown = 0
        self.unique = 0
        self.error = None

    def push(self, frame):
        if frame.shape[:2] != (HEIGHT, WIDTH):
            frame = cv2.resize(frame, (WIDTH, HEIGHT), interpolation=cv2.INTER_AREA)
        with self.lock:
            self.queue.append(frame)
            if len(self.queue) > QUEUE_MAX:
                while len(self.queue) > QUEUE_TRIM:
                    self.queue.popleft()

    def run(self):
        current, changed_at, filling = self.waiting, 0.0, True
        next_tick = time.perf_counter()
        while True:
            frame = None
            with self.lock:
                if filling and len(self.queue) >= PREFILL:
                    filling = False
                if not filling:
                    if self.queue:
                        frame = self.queue.popleft()
                    else:
                        filling = True
            now = time.perf_counter()
            if frame is not None:
                current, changed_at = frame, now
                self.unique += 1
                if self.unique == 1:
                    set_flag(self.ready_flag, True)
                    log("BRIDGE_READY: картинка с новым телом пошла в OBS Virtual Camera")
            elif current is not self.waiting and now - changed_at > STALE_S:
                current = self.waiting
            try:
                self.output(current)
            except Exception as error:
                self.error = error
                return
            self.shown += 1
            next_tick += 1.0 / FPS
            delay = next_tick - time.perf_counter()
            if delay > 0:
                time.sleep(delay)
            else:
                next_tick = time.perf_counter()


def set_flag(path, on):
    if not path:
        return
    try:
        if on:
            with open(path, "w", encoding="utf-8") as file:
                file.write("ready")
        elif os.path.isfile(path):
            os.remove(path)
    except OSError:
        pass


def beat(path):
    """"Пульс" для движка: пока файл меняется, движок знает, что мост жив."""
    if path:
        try:
            with open(path, "w", encoding="utf-8") as file:
                file.write(str(time.time()))
        except OSError:
            pass


# --- Связь с движком ---------------------------------------------------------


def start_message(cfg, session_id):
    message = {
        "type": "start",
        "session_id": session_id,
        "prompt": cfg["prompt"],
        "width": WIDTH,
        "height": HEIGHT,
        "fps": FPS,
        "use_pe": False,
        "detection_mode": "off",
        "output_quality": 85,
        "output_codec": "mjpeg",
        "input_codec": "mjpeg",
    }
    ref = cfg.get("ref_image") or ""
    if ref and os.path.isfile(ref):
        with open(ref, "rb") as file:
            data = base64.b64encode(file.read()).decode("ascii")
        kind = "png" if ref.lower().endswith(".png") else "jpeg"
        message["ref_image"] = f"data:image/{kind};base64,{data}"
    return message


async def one_session(cfg, camera, gate):
    """Одно подключение. Возвращает, сколько кадров получили."""
    import websockets

    session_id = uuid.uuid4().hex
    started = asyncio.Event()
    stats = {"recv": 0}

    async with websockets.connect(cfg["url"], max_size=None, ping_interval=None, open_timeout=60,
                                  compression=None) as ws:
        await ws.send(json.dumps(start_message(cfg, session_id)))

        async def sender():
            await started.wait()
            loop = asyncio.get_running_loop()
            seq, tick = 0, loop.time()
            while not camera.failed:
                frame = camera.frame
                if frame is not None:
                    ok, jpeg = cv2.imencode(".jpg", frame, [cv2.IMWRITE_JPEG_QUALITY, 88])
                    if ok:
                        seq += 1
                        await ws.send(json.dumps({"type": "frame_meta", "session_id": session_id, "seq": seq,
                                                  "t_capture_ms": time.time() * 1000.0}))
                        await ws.send(jpeg.tobytes())
                tick += 1.0 / FPS
                await asyncio.sleep(max(0.0, tick - loop.time()))
                tick = max(tick, loop.time() - 0.5)

        async def pinger():
            await started.wait()
            while True:
                await asyncio.sleep(1.0)
                await ws.send(json.dumps({"type": "ping", "session_id": session_id,
                                          "t": time.time() * 1000.0, "recv": stats["recv"]}))

        async def receiver():
            expecting = False
            async for message in ws:
                if isinstance(message, (bytes, bytearray)):
                    if expecting:
                        expecting = False
                        stats["recv"] += 1
                        gate.put(bytes(message))
                        if stats["recv"] % 4 == 0:
                            await ws.send(json.dumps({"type": "ack", "session_id": session_id, "recv": stats["recv"]}))
                    continue
                data = json.loads(message)
                kind = data.get("type")
                if kind == "output_frame":
                    expecting = True
                elif kind == "chunk_done":
                    await ws.send(json.dumps({"type": "ack", "session_id": session_id, "recv": stats["recv"]}))
                elif kind == "started":
                    if data.get("output_codec") != "mjpeg":
                        log("движок выбрал неподдерживаемый формат видео")
                        return
                    log(f"движок начал работу: {data.get('width')}x{data.get('height')}")
                    started.set()
                elif kind == "queue_position":
                    log("движок занят другим подключением, жду")
                elif kind == "error":
                    log(f"движок сообщил об ошибке: {data.get('message')}")
                    return
                elif kind == "session_timeout":
                    log("движок закрыл сеанс, подключаюсь заново")
                    return

        tasks = [asyncio.ensure_future(job()) for job in (sender, pinger, receiver)]
        try:
            await asyncio.wait(tasks, return_when=asyncio.FIRST_COMPLETED)
        finally:
            for task in tasks:
                task.cancel()
            results = await asyncio.gather(*tasks, return_exceptions=True)
        for error in results:
            if isinstance(error, Exception) and not stats["recv"]:
                log(f"связь прервалась: {error}")
    return stats["recv"]


async def main_loop(cfg, camera, gate, player, seconds):
    deadline = time.monotonic() + seconds if seconds else None
    fails, total, beat_at = 0, 0, 0.0
    while True:
        job = asyncio.ensure_future(one_session(cfg, camera, gate))
        while not job.done():
            await asyncio.wait({job}, timeout=0.5)
            if time.monotonic() - beat_at > 5:
                beat_at = time.monotonic()
                beat(cfg.get("beat_file", ""))
            stop_code = None
            if player.error is not None:
                log(f"виртуальная камера отключилась: {player.error}")
                stop_code = EXIT_VCAM
            elif deadline and time.monotonic() > deadline:
                stop_code = 0
            if stop_code is not None:
                job.cancel()
                await asyncio.gather(job, return_exceptions=True)
                return stop_code
        got = 0
        if job.exception() is None:
            got = job.result()
        else:
            log(f"не удалось подключиться к движку: {job.exception()}")
        total += got
        if camera.failed:
            log("камера недоступна")
            return EXIT_CAMERA
        fails = 0 if got else fails + 1
        if fails >= 6:
            return EXIT_SERVER
        await asyncio.sleep(2.0)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--config", required=True)
    parser.add_argument("--self-test", type=float, default=0, help="секунды: узор вместо камеры и без виртуальной камеры")
    args = parser.parse_args()
    cfg = read_json(args.config)
    ready_flag = cfg.get("ready_flag", "")
    set_flag(ready_flag, False)

    log("загружаю проверку содержимого")
    try:
        checker = Checker()
    except Exception as error:
        log(f"проверка содержимого не загрузилась: {type(error).__name__}: {error}")
        log("без неё замена тела не запускается")
        return EXIT_NSFW

    if args.self_test:
        camera, output, close = FakeCamera(), (lambda frame: None), (lambda: None)
    else:
        camera = Camera(int(cfg["camera_index"]))
        camera.start()
        camera.ready.wait(timeout=30)
        if camera.failed or camera.frame is None:
            log("камера не открылась: она занята другой программой или отключена")
            return EXIT_CAMERA
        try:
            import pyvirtualcam

            device = pyvirtualcam.Camera(width=WIDTH, height=HEIGHT, fps=FPS, fmt=pyvirtualcam.PixelFormat.BGR,
                                         backend="obs")
        except Exception as error:
            log(f"не открылась OBS Virtual Camera: {error}")
            return EXIT_VCAM
        output, close = device.send, device.close

    player = Player(output, ready_flag)
    gate = Gate(checker, player)
    player.start()
    gate.start()
    began = time.monotonic()
    code = 1
    try:
        code = asyncio.run(main_loop(cfg, camera, gate, player, args.self_test))
    except KeyboardInterrupt:
        code = 0
    finally:
        set_flag(ready_flag, False)
        if args.self_test:
            span = time.monotonic() - began
            print("AIS_JSON:" + json.dumps({"unique_shown": player.unique, "ticks": player.shown,
                                            "tick_fps": round(player.shown / span, 1), "hidden_trips": gate.trips}), flush=True)
        try:
            close()
        except Exception:
            pass
    return code


if __name__ == "__main__":
    sys.stdout.reconfigure(encoding="utf-8")
    sys.exit(main())

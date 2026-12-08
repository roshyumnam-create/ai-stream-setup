"""Работа со звуковыми устройствами и настройками голоса RVC.

Запускать из Python окружения RVC. Результат каждой команды пишется в файл --out (JSON, UTF-8).

  list                                   список устройств
  level   --hostapi H --device D         громкость микрофона за несколько секунд
  choose  --mic D --output D             подобрать звуковую систему, на которой всё открывается
  write   --config F --values V.json     записать configs/config.json
  verify  --config F                     проверить, что настройки ещё верны
"""
import argparse
import json
import os
import sys
import time

# Порядок важен: у WASAPI меньше задержка, MME самая неприхотливая.
HOSTAPIS = ["Windows WASAPI", "Windows DirectSound", "MME"]
SR_MODEL_RATES = [48000, 40000]


def load_sd():
    import sounddevice as sd

    return sd


def devices(sd):
    apis = sd.query_hostapis()
    rows = []
    for index, dev in enumerate(sd.query_devices()):
        api = apis[dev["hostapi"]]["name"]
        if api not in HOSTAPIS:
            continue
        rows.append(
            {
                "index": index,
                "name": dev["name"],
                "hostapi": api,
                "inputs": dev["max_input_channels"],
                "outputs": dev["max_output_channels"],
                "rate": int(dev["default_samplerate"]),
            }
        )
    return rows


def find(rows, hostapi, name, kind):
    """Ищет устройство по имени. У MME имена обрезаны до 31 символа, поэтому сравниваем и начало."""
    pool = [r for r in rows if r["hostapi"] == hostapi and r[kind] > 0]
    for row in pool:
        if row["name"] == name:
            return row
    for row in pool:
        a, b = row["name"], name
        short = min(len(a), len(b))
        if short >= 12 and a[:short] == b[:short]:
            return row
    return None


def cmd_list(args, sd):
    rows = devices(sd)
    default_in = None
    try:
        default_in = sd.query_devices(kind="input")["name"]
    except Exception:
        pass
    for hostapi in HOSTAPIS:
        inputs = [r for r in rows if r["hostapi"] == hostapi and r["inputs"] > 0]
        if inputs:
            break
    return {
        "hostapi": hostapi,
        "default_input": default_in or "",
        "inputs": [r["name"] for r in rows if r["hostapi"] == hostapi and r["inputs"] > 0],
        "outputs": [r["name"] for r in rows if r["hostapi"] == hostapi and r["outputs"] > 0],
        "all": rows,
    }


def cmd_level(args, sd):
    import numpy as np

    rows = devices(sd)
    errors = []
    for hostapi in HOSTAPIS:
        row = find(rows, hostapi, args.device, "inputs")
        if row is None:
            continue
        try:
            channels = min(row["inputs"], 2)
            data = sd.rec(
                int(args.seconds * row["rate"]),
                samplerate=row["rate"],
                channels=channels,
                device=row["index"],
                dtype="float32",
            )
            sd.wait()
            peak = float(np.abs(data).max())
            db = 20 * np.log10(max(peak, 1e-6))
            return {"ok": True, "peak_db": round(float(db), 1), "hostapi": hostapi}
        except Exception as error:
            errors.append(f"{hostapi}: {error}")
    return {"ok": False, "error": "; ".join(errors) or "device not found"}


def try_open(sd, source, target, rate):
    """Открывает поток ровно так, как это делает realtime_gui.py."""
    channels = min(source["inputs"], target["outputs"], 2)

    def silence(indata, outdata, frames, when, status):
        outdata[:] = 0

    stream = sd.Stream(
        callback=silence,
        blocksize=int(rate * 0.15),
        samplerate=rate,
        channels=channels,
        dtype="float32",
        device=(source["index"], target["index"]),
    )
    with stream:
        time.sleep(0.4)
        return [round(float(v), 3) for v in stream.latency]


def unique(rows, row, kind):
    """RVC берёт первое устройство с таким именем. Если имён-близнецов несколько, выбор ненадёжен."""
    same = [r for r in rows if r["hostapi"] == row["hostapi"] and r[kind] > 0 and r["name"] == row["name"]]
    return same[0]["index"] == row["index"]


def cmd_choose(args, sd):
    rows = devices(sd)
    errors = []
    for hostapi in HOSTAPIS:
        source = find(rows, hostapi, args.mic, "inputs")
        target = find(rows, hostapi, args.output, "outputs")
        if source is None or target is None:
            errors.append(f"{hostapi}: device not found")
            continue
        if not (unique(rows, source, "inputs") and unique(rows, target, "outputs")):
            errors.append(f"{hostapi}: duplicate names")
            continue
        # WASAPI не умеет менять частоту, поэтому для неё берём частоту устройства.
        if hostapi == "Windows WASAPI":
            plans = [("sr_device", [source["rate"]])]
        else:
            plans = [("sr_model", SR_MODEL_RATES), ("sr_device", [source["rate"]])]
        for sr_type, rates in plans:
            try:
                latency = None
                for rate in rates:
                    latency = try_open(sd, source, target, rate)
                return {
                    "ok": True,
                    "sg_hostapi": hostapi,
                    "sg_input_device": source["name"],
                    "sg_output_device": target["name"],
                    "sr_type": sr_type,
                    "latency": latency,
                    "errors": errors,
                }
            except Exception as error:
                errors.append(f"{hostapi}/{sr_type}: {error}")
    return {"ok": False, "errors": errors}


DEFAULTS = {
    "pth_path": "",
    "index_path": "",
    "sg_hostapi": "",
    "sg_wasapi_exclusive": False,
    "sg_input_device": "",
    "sg_output_device": "",
    "sr_type": "sr_model",
    "threhold": -45,
    "pitch": 12,
    "formant": 0.0,
    "rms_mix_rate": 0.5,
    "index_rate": 0.3,
    "block_time": 0.15,
    "crossfade_length": 0.05,
    "extra_time": 2.0,
    "f0method": "rmvpe",
}


def read_json(path):
    with open(path, "r", encoding="utf-8-sig") as file:
        return json.load(file)


def cmd_write(args, sd):
    config = dict(DEFAULTS)
    if args.keep and os.path.isfile(args.config):
        try:
            old = read_json(args.config)
            config.update({k: v for k, v in old.items() if k in DEFAULTS})
        except Exception:
            pass
    values = read_json(args.values)
    config.update({k: v for k, v in values.items() if k in DEFAULTS and v is not None})
    # ensure_ascii=True обязателен: на русской Windows RVC читает файл в кодировке cp1251,
    # и кириллица в имени микрофона превратилась бы в мусор.
    temporary = args.config + ".tmp"
    with open(temporary, "w", encoding="ascii") as file:
        json.dump(config, file, ensure_ascii=True, indent=2)
    os.replace(temporary, args.config)
    return {"ok": True, "config": config}


def cmd_verify(args, sd):
    problems = []
    try:
        config = read_json(args.config)
    except Exception as error:
        return {"ok": False, "problems": ["config"], "error": str(error), "config": {}}
    rows = devices(sd)
    names_in = [r["name"] for r in rows if r["hostapi"] == config.get("sg_hostapi") and r["inputs"] > 0]
    names_out = [r["name"] for r in rows if r["hostapi"] == config.get("sg_hostapi") and r["outputs"] > 0]
    if config.get("sg_input_device") not in names_in:
        problems.append("input")
    if config.get("sg_output_device") not in names_out:
        problems.append("output")
    pth = config.get("pth_path", "")
    index = config.get("index_path", "")
    if not pth or not os.path.isfile(pth):
        problems.append("pth")
    if float(config.get("index_rate", 0) or 0) != 0 and not os.path.isfile(index):
        problems.append("index")
    if not (pth + index).isascii():
        problems.append("ascii")
    return {"ok": not problems, "problems": problems, "config": config}


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("command", choices=["list", "level", "choose", "write", "verify"])
    parser.add_argument("--out", required=True)
    parser.add_argument("--device", default="")
    parser.add_argument("--seconds", type=float, default=4.0)
    parser.add_argument("--mic", default="")
    parser.add_argument("--output", default="")
    parser.add_argument("--config", default="")
    parser.add_argument("--values", default="")
    parser.add_argument("--names", default="", help="JSON-файл с mic/output/device (кириллица в аргументах ненадёжна)")
    parser.add_argument("--keep", action="store_true")
    args = parser.parse_args()
    if args.names:
        for key, value in read_json(args.names).items():
            setattr(args, key, value)

    try:
        sd = load_sd() if args.command != "write" else None
        result = globals()[f"cmd_{args.command}"](args, sd)
        code = 0
    except Exception as error:
        result = {"ok": False, "error": f"{type(error).__name__}: {error}"}
        code = 1
    with open(args.out, "w", encoding="utf-8") as file:
        json.dump(result, file, ensure_ascii=True)
    return code


if __name__ == "__main__":
    sys.exit(main())

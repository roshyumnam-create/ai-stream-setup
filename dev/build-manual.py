"""Собирает ИНСТРУКЦИЯ.html из dev/manual/manual.html: картинки вшиваются внутрь, файл работает без интернета."""
import base64
import pathlib
import re
import sys

sys.stdout.reconfigure(encoding="utf-8")
ROOT = pathlib.Path(__file__).resolve().parent.parent
SRC = ROOT / "dev" / "manual"

html = (SRC / "manual.html").read_text(encoding="utf-8")


def image(match):
    data = (SRC / "img" / match.group(1)).read_bytes()
    return "data:image/png;base64," + base64.b64encode(data).decode("ascii")


html = re.sub(r"@@IMG:([a-z0-9_.-]+)@@", image, html)

# Каждый код ошибки из скриптов обязан иметь раздел в инструкции.
codes = set()
for file in (ROOT / "setup").rglob("*.ps1"):
    codes |= set(re.findall(r"-(?:Fallback)?Code '(\d-\d)'", file.read_text(encoding="utf-8-sig")))
missing = sorted(code for code in codes if f'id="err-{code}"' not in html)
anchors = set(re.findall(r'href="#([^"]+)"', html))
ids = set(re.findall(r'id="([^"]+)"', html))
broken = sorted(anchors - ids)
if missing or broken:
    sys.exit(f"Нет разделов для ошибок: {missing}; битые ссылки: {broken}")

(ROOT / "ИНСТРУКЦИЯ.html").write_text(html, encoding="utf-8", newline="\n")
print(f"ИНСТРУКЦИЯ.html: {len(html) // 1024} КБ, кодов ошибок: {len(codes)}, ссылок: {len(anchors)}")

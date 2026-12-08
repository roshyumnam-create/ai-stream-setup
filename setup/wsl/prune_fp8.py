"""Оставляет в joyomni_ops/csrc/fp8_gemm.cu только ветку для RTX 50 (sm_120). Вызывает build.sh перед сборкой.

В исходнике есть ветки для sm_89, sm_90, sm_100 и sm_120, и шаблоны всех четырёх компилируются, даже
когда сборка идёт под одну видеокарту. На RTX 5090 выполняется только sm_120, остальное лишь занимает
больше 16 ГБ памяти и час времени. Код ветки sm_120 не меняется.
"""
import sys

START = "  } else if (sm_version >= 100) {"
END = "  TORCH_CHECK_NOT_IMPLEMENTED(false,"


def prune(text):
    if START not in text and END in text:
        return text  # уже сделано
    if text.count(START) != 1 or text.count(END) != 1 or text.index(START) > text.index(END):
        raise SystemExit("fp8_gemm.cu does not look as expected")
    return text[:text.index(START)] + "  }\n#endif\n\n" + text[text.index(END):]


if __name__ == "__main__":
    path = sys.argv[1]
    with open(path, encoding="utf-8") as file:
        source = file.read()
    with open(path, "w", encoding="utf-8") as file:
        file.write(prune(source))

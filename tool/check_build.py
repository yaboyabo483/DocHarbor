"""检查编译产物里有没有不该出现的字符串（机器路径、私有仓库名等）。

用法：
    python tool/check_build.py [--forbid 关键字]... <app.so|apk>...

默认只查机器绝对路径；其它关键字用 --forbid 临时传入，**不要把别人的仓库名写进本文件**。
Dart AOT 快照里 ASCII 按单字节、中文按 UTF-16LE 存，两种编码都会查。
退出码 0 = 干净。
"""

from __future__ import annotations

import argparse
import sys
import zipfile

# 只放"任何项目都不该出现"的东西：开发机路径（拆开写，避免本文件自身命中扫描）。
_SEP = chr(92)
DEFAULT_FORBIDDEN = [f"C:{_SEP}Users{_SEP}", "C:/Users/", "/Users/", "/home/"]


def read_bytes(path: str) -> bytes:
    if path.endswith(".apk"):
        with zipfile.ZipFile(path) as z:
            return z.read("lib/arm64-v8a/libapp.so")
    with open(path, "rb") as f:
        return f.read()


def occurrences(data: bytes, needle: str) -> bool:
    if needle.encode("utf-8") in data:
        return True
    return needle.encode("utf-16-le") in data


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--forbid", action="append", default=[])
    ap.add_argument("files", nargs="+")
    args = ap.parse_args()

    needles = DEFAULT_FORBIDDEN + args.forbid
    bad = 0
    for path in args.files:
        data = read_bytes(path)
        print(f"== {path} ({len(data) // 1024} KB)")
        for needle in needles:
            hit = occurrences(data, needle)
            print(f"   {'LEAK' if hit else 'ok  '}  {needle}")
            bad += 1 if hit else 0
    print("RESULT:", "CLEAN" if bad == 0 else f"{bad} ISSUE(S)")
    return 0 if bad == 0 else 1


if __name__ == "__main__":
    sys.exit(main())

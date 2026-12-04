"""发布前净化：把编译产物里泄露的开发机绝对路径换成中性路径。

Flutter 的 AOT 快照会保留 `dart_plugin_registrant.dart` 的 file URI，
Windows 包还会带一份 native_assets.json（里面是 sqlite3.dll 的绝对路径）。
两者都会把构建机的用户名/目录结构带进发行包，这里统一抹掉：

- app.so / libapp.so：等长字节替换（快照里的字符串有长度表，**必须等长**）
- native_assets.json：按 JSON 重新序列化，前缀换成中性目录

用法：
    python tool/sanitize_build.py --root C:/Users/me/proj dist/docharbor-windows
    python tool/sanitize_build.py --root C:/Users/me/proj dist/docharbor-android/xxx.apk
"""

from __future__ import annotations

import argparse
import io
import json
import os
import sys
import zipfile

NEUTRAL = "C:/build/dh"


def neutral_same_length(original: str) -> str:
    """生成与 original 等长、且不含个人信息的路径。"""
    pad = len(original) - len(NEUTRAL)
    if pad <= 0:
        return NEUTRAL[: len(original)]
    # 用 x 填充成多级目录，看起来仍是合法路径
    filler = "/x" * (pad // 2) + ("x" if pad % 2 else "")
    return NEUTRAL + filler


def patch_bytes(data: bytes, pairs: list[tuple[bytes, bytes]]) -> tuple[bytes, int]:
    total = 0
    for old, new in pairs:
        if len(old) != len(new):
            raise ValueError(f"replacement length mismatch: {old!r}")
        count = data.count(old)
        if count:
            data = data.replace(old, new)
            total += count
    return data, total


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--root", required=True, help="构建时的项目绝对路径，如 C:/Users/name/proj")
    ap.add_argument("targets", nargs="+")
    args = ap.parse_args()

    root = args.root.replace("\\", "/").rstrip("/")
    root_bs = root.replace("/", "\\")
    new_fwd = neutral_same_length(root)
    new_bs = new_fwd.replace("/", "\\")
    pairs = [
        (root.encode(), new_fwd.encode()),
        (root_bs.encode(), new_bs.encode()),
    ]

    for target in args.targets:
        if os.path.isdir(target):
            changed = 0
            for base, _, files in os.walk(target):
                for f in files:
                    p = os.path.join(base, f)
                    if f == "native_assets.json":
                        with open(p, encoding="utf-8") as fh:
                            doc = json.load(fh)

                        def fix(node):
                            if isinstance(node, dict):
                                return {k: fix(v) for k, v in node.items()}
                            if isinstance(node, list):
                                return [fix(v) for v in node]
                            if isinstance(node, str) and root_bs in node:
                                return node.replace(root_bs, new_bs)
                            return node

                        with open(p, "w", encoding="utf-8") as fh:
                            json.dump(fix(doc), fh, separators=(",", ":"))
                        print(f"  sanitized {os.path.relpath(p, target)}")
                        changed += 1
                    elif f.endswith(".so"):
                        with open(p, "rb") as fh:
                            data = fh.read()
                        patched, n = patch_bytes(data, pairs)
                        if n:
                            with open(p, "wb") as fh:
                                fh.write(patched)
                            print(f"  patched {os.path.relpath(p, target)} ({n} hit)")
                            changed += 1
            print(f"{target}: {changed} file(s) sanitized")
        elif target.endswith(".apk"):
            buf = io.BytesIO()
            hits = 0
            with zipfile.ZipFile(target) as zin, zipfile.ZipFile(buf, "w", zipfile.ZIP_DEFLATED) as zout:
                for item in zin.infolist():
                    data = zin.read(item.filename)
                    if item.filename.endswith(".so"):
                        data, n = patch_bytes(data, pairs)
                        hits += n
                    zout.writestr(item, data)
            with open(target, "wb") as fh:
                fh.write(buf.getvalue())
            print(f"{target}: apk rewritten ({hits} hit)")
        else:
            print(f"skip {target}")

    # 自检
    leaks = 0
    for target in args.targets:
        blobs = []
        if os.path.isdir(target):
            blobs = [os.path.join(b, f) for b, _, fs in os.walk(target) for f in fs if f.endswith((".so", ".json"))]
        elif target.endswith(".apk"):
            with zipfile.ZipFile(target) as z:
                for n in z.namelist():
                    if n.endswith(".so"):
                        if root.encode() in z.read(n) or root_bs.encode() in z.read(n):
                            leaks += 1
            continue
        for p in blobs:
            with open(p, "rb") as fh:
                d = fh.read()
            if root.encode() in d or root_bs.encode() in d:
                print("  LEAK REMAINS:", p)
                leaks += 1
    print("RESULT:", "CLEAN" if leaks == 0 else f"{leaks} LEAK(S)")
    return 0 if leaks == 0 else 1


if __name__ == "__main__":
    sys.exit(main())

"""在 APK 里就地替换 libapp.so 内的字符串，保持 zip 布局、存储方式与对齐不变。

为什么不用 zipfile 重写：那会重新压缩所有条目、改变条目偏移与对齐，
Android 12+ 的 `extractNativeLibs=false` 对 .so 的页对齐很敏感，重写后极易
`dlopen` 失败 —— 表现就是打开黑屏。

这里直接改字节：等长替换 + 两个位置（local header / central directory）的 CRC 重算，
条目偏移、大小、对齐全部保持原样，之后只需重新签名。
"""

from __future__ import annotations

import argparse
import struct
import sys
import zlib

LOCAL_SIG = b"PK\x03\x04"
CD_SIG = b"PK\x01\x02"
EOCD_SIG = b"PK\x05\x06"


def find_eocd(data: bytes) -> int:
    start = max(0, len(data) - 66000)
    idx = data.rfind(EOCD_SIG, start)
    if idx < 0:
        raise SystemExit("EOCD not found")
    return idx


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("apk")
    ap.add_argument("--root", required=True, help="要抹掉的绝对路径，如 C:/Users/name/proj")
    args = ap.parse_args()

    root = args.root.replace("\\", "/").rstrip("/")
    neutral = "C:/build/dh"
    pad = len(root) - len(neutral)
    if pad < 0:
        raise SystemExit("root path shorter than neutral placeholder")
    neutral += "/x" * (pad // 2) + ("x" if pad % 2 else "")
    pairs = [(root.encode(), neutral.encode()), (root.replace("/", "\\").encode(), neutral.replace("/", "\\").encode())]

    with open(args.apk, "rb") as f:
        data = bytearray(f.read())

    eocd = find_eocd(data)
    total = struct.unpack_from("<H", data, eocd + 10)[0]
    cd_off = struct.unpack_from("<I", data, eocd + 16)[0]

    pos = cd_off
    hits = 0
    patched_entries = 0
    for _ in range(total):
        assert data[pos : pos + 4] == CD_SIG, f"bad central directory at {pos}"
        method = struct.unpack_from("<H", data, pos + 10)[0]
        crc = struct.unpack_from("<I", data, pos + 16)[0]
        csize = struct.unpack_from("<I", data, pos + 20)[0]
        usize = struct.unpack_from("<I", data, pos + 24)[0]
        name_len = struct.unpack_from("<H", data, pos + 28)[0]
        extra_len = struct.unpack_from("<H", data, pos + 30)[0]
        comment_len = struct.unpack_from("<H", data, pos + 32)[0]
        local_off = struct.unpack_from("<I", data, pos + 42)[0]
        name = bytes(data[pos + 46 : pos + 46 + name_len]).decode("utf-8", "replace")

        if name.endswith(".so"):
            if method != 0:
                print(f"  SKIP compressed entry: {name}")
            else:
                ln = struct.unpack_from("<H", data, local_off + 26)[0]
                le = struct.unpack_from("<H", data, local_off + 28)[0]
                start = local_off + 30 + ln + le
                blob = bytearray(data[start : start + usize])
                changed = 0
                for old, new in pairs:
                    n = blob.count(old)
                    if n:
                        blob = bytearray(bytes(blob).replace(old, new))
                        changed += n
                if changed:
                    new_crc = zlib.crc32(bytes(blob)) & 0xFFFFFFFF
                    data[start : start + usize] = blob
                    struct.pack_into("<I", data, local_off + 14, new_crc)
                    struct.pack_into("<I", data, pos + 16, new_crc)
                    hits += changed
                    patched_entries += 1
                    print(f"  patched {name}: {changed} hit(s), crc {crc:08x} -> {new_crc:08x}")

        pos += 46 + name_len + extra_len + comment_len
    _ = csize

    with open(args.apk, "wb") as f:
        f.write(data)
    print(f"entries={total} patched_entries={patched_entries} hits={hits}")
    return 0 if hits else 1


if __name__ == "__main__":
    sys.exit(main())

"""打包并发布 GitHub Release（Windows 便携版 zip + Android APK）。

用法：
    python tool/release.py --token <PAT> --tag v1.0.0 --repo DocHarbor

做三件事：
1. 把 dist/docharbor-windows 压成 zip（含 data/ 说明文件）
2. 计算两个产物的 sha256
3. 调 API 建 release 并上传资产
"""

from __future__ import annotations

import argparse
import hashlib
import json
import os
import sys
import urllib.error
import urllib.parse
import urllib.request
import zipfile

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
API = "https://api.github.com"
DIST = os.path.join(ROOT, "dist")


def sha256(path: str) -> str:
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for chunk in iter(lambda: f.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


def api(token: str, method: str, url: str, payload: dict | None = None) -> tuple[int, dict]:
    data = json.dumps(payload).encode() if payload is not None else None
    req = urllib.request.Request(
        url,
        data=data,
        method=method,
        headers={
            "Authorization": f"Bearer {token}",
            "Accept": "application/vnd.github+json",
            "X-GitHub-Api-Version": "2022-11-28",
            "User-Agent": "DocHarbor-Release",
            "Content-Type": "application/json",
        },
    )
    try:
        with urllib.request.urlopen(req, timeout=60) as resp:
            return resp.status, json.loads(resp.read().decode() or "{}")
    except urllib.error.HTTPError as e:
        body = e.read().decode() or "{}"
        try:
            parsed = json.loads(body)
        except json.JSONDecodeError:
            parsed = {"message": body}
        return e.code, parsed


def upload(token: str, url: str, path: str, content_type: str) -> bool:
    name = os.path.basename(path)
    size = os.path.getsize(path)
    print(f"upload {name} ({size // 1048576} MB) ...", flush=True)
    with open(path, "rb") as f:
        req = urllib.request.Request(
            url.replace("{?name,label}", "") + f"?name={urllib.parse.quote(name)}",
            data=f.read(),
            method="POST",
            headers={
                "Authorization": f"Bearer {token}",
                "Accept": "application/vnd.github+json",
                "Content-Type": content_type,
                "Content-Length": str(size),
                "User-Agent": "DocHarbor-Release",
            },
        )
        try:
            with urllib.request.urlopen(req, timeout=600) as resp:
                print(" ", resp.status, json.loads(resp.read().decode()).get("browser_download_url"))
                return True
        except urllib.error.HTTPError as e:
            print("  FAILED", e.code, e.read().decode()[:300])
            return False


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--token", default="")
    ap.add_argument("--repo", default="DocHarbor")
    ap.add_argument("--tag", default="v1.0.0")
    ap.add_argument("--version", default="1.0.0")
    ap.add_argument("--zip-only", action="store_true", help="只打便携包，不发布")
    args = ap.parse_args()

    status, me = (0, {})
    if not args.zip_only:
        status, me = api(args.token, "GET", f"{API}/user")
        if status != 200:
            print("AUTH_FAILED", status, me.get("message"))
            return 2
    owner = me.get("login", "owner")
    full = f"{owner}/{args.repo}"

    win_dir = os.path.join(DIST, "docharbor-windows")
    apk = os.path.join(DIST, "docharbor-android", f"docharbor-{args.version}.apk")
    if not os.path.isdir(win_dir):
        print("MISSING", win_dir)
        return 3
    if not os.path.exists(apk):
        print("MISSING", apk)
        return 3

    zip_path = os.path.join(DIST, f"DocHarbor-{args.version}-windows-x64-portable.zip")
    print("zipping windows build ...", flush=True)
    # release 包只需要 AOT 产物；kernel_blob / *_snapshot_data 是调试期残留，
    # 既会让包变大，又可能夹带旧版本字符串。
    debug_only = {"kernel_blob.bin", "isolate_snapshot_data", "vm_snapshot_data"}
    skipped = 0
    with zipfile.ZipFile(zip_path, "w", zipfile.ZIP_DEFLATED, compresslevel=6) as z:
        for base, dirs, files in os.walk(win_dir):
            # 只打运行时资源，绝不打包应用自己的数据（配置/数据库/日志/图片缓存）
            rel_base = os.path.relpath(base, win_dir).replace("\\", "/")
            if rel_base.startswith("data/docharbor"):
                skipped += len(files)
                continue
            dirs[:] = [d for d in dirs if not (rel_base == "data" and d == "docharbor") and d != "native_assets"]
            for f in files:
                if f in debug_only:
                    skipped += 1
                    continue
                src = os.path.join(base, f)
                rel = os.path.relpath(src, win_dir)
                z.write(src, os.path.join(f"DocHarbor-{args.version}", rel))
    if skipped:
        print(f"  skipped {skipped} non-release file(s) under data/")

    win_sha, apk_sha = sha256(zip_path), sha256(apk)
    win_mb = os.path.getsize(zip_path) // 1048576
    apk_mb = os.path.getsize(apk) // 1048576

    if args.zip_only:
        print(f"zip ready: {zip_path} ({win_mb} MB) sha256={win_sha}")
        return 0

    body = f"""## DocHarbor {args.version}

把 GitHub 上的资料库读成一本书 · Windows / Android 单代码库

### 亮点

- **零结构假设**：启动时拉一次全量 Git Trees，运行时判断"哪个目录有 README = 一章"
- **链接即导航**：README 之间的 `./`、`../` 重建为有向图，自动生成上一篇/下一篇与相关文档
- **应用内加速**：只换 TCP 建连目标，SNI 与证书校验仍按原域名；不改 hosts、不要权限
- **双启动模式**：在线优先（缓存秒开）或本地优先（不联网也能启动）
- **离线可读**：正文/图片落盘，FTS5 全文搜索，断点续传的快照
- **容错**：文件树四级降级、fork 相似度闸门、图片三链路（raw / jsDelivr / API raw）

### 下载

| 平台 | 文件 | 大小 | SHA-256 |
|---|---|---|---|
| Windows x64（便携） | `DocHarbor-{args.version}-windows-x64-portable.zip` | {win_mb} MB | `{win_sha}` |
| Android（arm64 / armv7 / x86_64） | `docharbor-{args.version}.apk` | {apk_mb} MB | `{apk_sha}` |

**Windows**：解压到任意目录（不要放 `Program Files`），双击 `docharbor.exe`。
配置、数据库、图片都在同目录 `data/docharbor/`，不写注册表、不写 AppData。

**Android**：直接安装 APK。release 版目前用调试签名，仅用于自用/内测。

### 首次使用

1. 粘贴一个 GitHub 仓库地址（不内置任何仓库）
2. 设置 → GitHub Token：匿名只有 60 次/小时，填只读 PAT 提到 5000 次/小时
3. 顶部节点芯片 → 立即测速 → 选综合延迟最低的节点

### 已知限制

- 未做代码签名，Windows SmartScreen / Android 可能提示"未知来源"
- 弱网、抓包、60fps 这类端到端指标需要在你自己的网络环境复测

### 许可证

[PolyForm Noncommercial 1.0.0](https://github.com/{full}/blob/main/LICENSE) —— 个人/研究/非营利可用，**禁止商业用途**。
"""

    status, rel = api(
        args.token,
        "POST",
        f"{API}/repos/{full}/releases",
        {
            "tag_name": args.tag,
            "name": f"DocHarbor {args.version}",
            "body": body,
            "draft": False,
            "prerelease": False,
        },
    )
    if status == 422 and "already_exists" in json.dumps(rel):
        status, rel = api(args.token, "GET", f"{API}/repos/{full}/releases/tags/{args.tag}")
    if status not in (200, 201):
        print("RELEASE_FAILED", status, rel.get("message"))
        return 4
    print("release:", rel.get("html_url"))

    ok = upload(args.token, rel["upload_url"], zip_path, "application/zip")
    ok = upload(args.token, rel["upload_url"], apk, "application/vnd.android.package-archive") and ok
    print("ASSETS_OK" if ok else "ASSETS_PARTIAL")
    return 0 if ok else 5


if __name__ == "__main__":
    sys.exit(main())

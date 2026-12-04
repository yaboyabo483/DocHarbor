"""把净化后的仓库与产物发布到 GitHub（可整仓重建，彻底清掉旧对象）。

用法：
    python tool/publish_clean.py --token <PAT> --repo DocHarbor --version 1.0.1 --tag v1.0.1 --recreate

步骤：
1. 校验 token
2. （--recreate）删除并重建仓库 —— 旧 commit 彻底消失，而不是只变成不可达
3. 强制推送 main（单条干净历史）
4. 重建 tag
5. 删掉旧 release（连同带隐私的资产），用 dist/ 里的净化产物重新发布
6. 设置 topics
"""

from __future__ import annotations

import argparse
import base64
import json
import os
import subprocess
import sys
import urllib.error
import urllib.request

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
API = "https://api.github.com"


def call(token: str, method: str, url: str, payload: dict | None = None) -> tuple[int, object]:
    data = json.dumps(payload).encode() if payload is not None else None
    req = urllib.request.Request(
        url,
        method=method,
        data=data,
        headers={
            "Authorization": f"Bearer {token}",
            "Accept": "application/vnd.github+json",
            "X-GitHub-Api-Version": "2022-11-28",
            "User-Agent": "DocHarbor-Publish",
            "Content-Type": "application/json",
        },
    )
    try:
        with urllib.request.urlopen(req, timeout=60) as resp:
            body = resp.read().decode() or "{}"
            return resp.status, json.loads(body) if body.strip().startswith(("{", "[")) else body
    except urllib.error.HTTPError as e:
        body = e.read().decode() or "{}"
        try:
            return e.code, json.loads(body)
        except json.JSONDecodeError:
            return e.code, {"message": body}


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--token", required=True)
    ap.add_argument("--repo", default="DocHarbor")
    ap.add_argument("--tag", default="v1.0.1")
    ap.add_argument("--version", default="1.0.1")
    ap.add_argument("--recreate", action="store_true", help="先删库再建库（需要 delete_repo 权限）")
    ap.add_argument("--force", action="store_true", default=True)
    args = ap.parse_args()

    status, me = call(args.token, "GET", f"{API}/user")
    if status != 200:
        print("AUTH_FAILED", status, me.get("message") if isinstance(me, dict) else me)
        return 2
    owner = me["login"]
    full = f"{owner}/{args.repo}"
    web = f"https://github.com/{full}.git"
    print("account:", owner)

    if args.recreate:
        status, body = call(args.token, "DELETE", f"{API}/repos/{full}")
        print("delete repo:", status)
        if status not in (204, 404):
            print("  DELETE_FAILED —— token 缺少 delete_repo 权限，改用强推清历史")
    status, body = call(
        args.token,
        "POST",
        f"{API}/user/repos",
        {
            "name": args.repo,
            "description": "把 GitHub 上的资料库读成一本书 · 可移植的 Windows / Android 阅读器",
            "private": False,
            "has_issues": True,
            "has_wiki": False,
            "has_projects": False,
            "auto_init": False,
        },
    )
    print("create repo:", status, "https://github.com/" + full)

    env = dict(os.environ)
    env["GIT_AUTHOR_NAME"] = env["GIT_COMMITTER_NAME"] = "DocHarbor"
    env["GIT_AUTHOR_EMAIL"] = env["GIT_COMMITTER_EMAIL"] = f"{owner}@users.noreply.github.com"
    auth = base64.b64encode(f"x-access-token:{args.token}".encode()).decode()

    def git(*cmd: str) -> int:
        line = [
            "git",
            "-c",
            "http.sslBackend=openssl",
            "-c",
            "credential.helper=",
            "-c",
            f"http.extraHeader=AUTHORIZATION: basic {auth}",
            *cmd,
        ]
        print("$ git", " ".join(cmd))
        return subprocess.call(line, cwd=ROOT, env=env)

    subprocess.call(["git", "remote", "remove", "origin"], cwd=ROOT, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    subprocess.call(["git", "remote", "add", "origin", web], cwd=ROOT)

    if git("push", "--force", "-u", "origin", "main") != 0:
        print("PUSH_FAILED")
        return 4
    git("push", "origin", f":refs/tags/{args.tag}")
    if git("push", "origin", args.tag) != 0:
        print("TAG_PUSH_FAILED")
        return 5

    # 旧 release（可能带着带隐私的资产）整个删掉，再让 release.py 重新建
    status, rel = call(args.token, "GET", f"{API}/repos/{full}/releases/tags/{args.tag}")
    if status == 200:
        call(args.token, "DELETE", f"{API}/repos/{full}/releases/{rel['id']}")
        print("old release deleted")

    rc = subprocess.call(
        [
            sys.executable,
            os.path.join(ROOT, "tool", "release.py"),
            "--token",
            args.token,
            "--repo",
            args.repo,
            "--tag",
            args.tag,
            "--version",
            args.version,
        ]
    )
    if rc != 0:
        print("RELEASE_FAILED", rc)
        return 6

    call(args.token, "PUT", f"{API}/repos/{full}/topics", {"names": ["flutter", "dart", "markdown", "github", "reader", "offline-first"]})
    print("DONE https://github.com/" + full)
    return 0


if __name__ == "__main__":
    sys.exit(main())

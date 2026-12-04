"""把本地仓库发布到 GitHub：建库 → 配 remote → 推 main 与 tag。

用法：
    python tool/publish.py --token <PAT> --repo DocHarbor [--private]

安全约定：
- token 只在本进程内存里用一次，不写入 .git/config、不落盘
- 推送走 `http.extraHeader` 的临时 Authorization，推完即失效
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


def api(token: str, method: str, path: str, payload: dict | None = None) -> tuple[int, dict]:
    data = json.dumps(payload).encode() if payload is not None else None
    req = urllib.request.Request(
        API + path,
        data=data,
        method=method,
        headers={
            "Authorization": f"Bearer {token}",
            "Accept": "application/vnd.github+json",
            "X-GitHub-Api-Version": "2022-11-28",
            "User-Agent": "DocHarbor-Publish",
            "Content-Type": "application/json",
        },
    )
    try:
        with urllib.request.urlopen(req, timeout=30) as resp:
            body = resp.read().decode() or "{}"
            return resp.status, json.loads(body)
    except urllib.error.HTTPError as e:
        body = e.read().decode() or "{}"
        try:
            parsed = json.loads(body)
        except json.JSONDecodeError:
            parsed = {"message": body}
        return e.code, parsed


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--token", required=True)
    ap.add_argument("--repo", default="DocHarbor")
    ap.add_argument("--private", action="store_true")
    ap.add_argument("--description", default="把 GitHub 上的资料库读成一本书 · 可移植的 Windows / Android 阅读器")
    args = ap.parse_args()

    status, me = api(args.token, "GET", "/user")
    if status != 200:
        print("AUTH_FAILED", status, me.get("message"))
        return 2
    owner = me["login"]
    print("account:", owner)

    status, repo = api(
        args.token,
        "POST",
        "/user/repos",
        {
            "name": args.repo,
            "description": args.description,
            "private": args.private,
            "has_issues": True,
            "has_wiki": False,
            "has_projects": False,
            "auto_init": False,
        },
    )
    if status == 201:
        print("created:", repo["html_url"])
    elif status == 422:
        print("repo exists, reuse:", f"https://github.com/{owner}/{args.repo}")
    else:
        print("CREATE_FAILED", status, repo.get("message"))
        return 3

    full = f"{owner}/{args.repo}"
    web = f"https://github.com/{full}.git"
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
        return subprocess.call(line, cwd=ROOT)

    if git("remote", "get-url", "origin") != 0:
        subprocess.call(["git", "remote", "add", "origin", web], cwd=ROOT)
    else:
        subprocess.call(["git", "remote", "set-url", "origin", web], cwd=ROOT)

    code = git("push", "-u", "origin", "main")
    if code != 0:
        print("PUSH_FAILED", code)
        return 4
    git("push", "origin", "--tags")

    status, repo = api(args.token, "PATCH", f"/repos/{full}", {"topics": ["flutter", "markdown", "github", "reader", "offline-first"]})
    if status == 200:
        print("topics set")

    print("DONE", f"https://github.com/{full}")
    return 0


if __name__ == "__main__":
    sys.exit(main())

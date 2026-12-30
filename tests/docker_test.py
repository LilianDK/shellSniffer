"""Checks a running shellSniffer container from the outside: token, sign-in cookie, capture, hardening.

    python tests/docker_test.py <image>      (needs Docker; removes its container afterwards)

Starts the image with the same restrictions as docker-compose.yml. Exit code 0 = all checks passed.
"""
import json
import subprocess
import sys
import time
import urllib.error
import urllib.request

IMAGE = sys.argv[1]
NAME = "shellsniffer-docker-test"
TOKEN = "docker-test-token"
FAILED = []


def docker(*args: str, ok: bool = True) -> subprocess.CompletedProcess:
    r = subprocess.run(["docker", *args], capture_output=True, text=True)
    if ok and r.returncode:
        raise SystemExit(f"docker {args[0]} failed: {r.stderr}")
    return r


def check(name: str, cond: bool, extra: str = "") -> None:
    print(("  ok    " if cond else "  FAIL  ") + name + (f"  ({extra})" if extra and not cond else ""))
    if not cond:
        FAILED.append(name)


class NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, *a):
        return None


opener = urllib.request.build_opener(urllib.request.ProxyHandler({}), NoRedirect)


def call(path: str, headers=None, body=None):
    data = json.dumps(body).encode() if body is not None else None
    req = urllib.request.Request(BASE + path, data=data, headers={"content-type": "application/json", **(headers or {})})
    try:
        with opener.open(req, timeout=10) as r:
            return r.status, r.read().decode(), r.headers
    except urllib.error.HTTPError as e:
        return e.code, e.read().decode(), e.headers


def python(code: str) -> str:
    return docker("exec", NAME, "/app/.venv/bin/python", "-c", code).stdout.strip()


docker("rm", "-f", "-v", NAME, ok=False)
docker("run", "-d", "--name", NAME, "-p", "127.0.0.1::8765", "-e", f"SHELLSNIFFER_TOKEN={TOKEN}", "-e", "TZ=Asia/Tokyo",
       "--read-only", "--tmpfs", "/tmp:mode=1777,size=64m,noexec,nosuid,nodev", "--cap-drop", "ALL",
       "--security-opt", "no-new-privileges:true", "--pids-limit", "128", "--memory", "1g", IMAGE)
try:
    BASE = "http://" + docker("port", NAME, "8765").stdout.split()[0]
    state = ""
    for _ in range(45):
        state = docker("inspect", "-f", "{{.State.Status}} {{.State.Health.Status}}", NAME).stdout.strip()
        if state != "running starting":
            break
        time.sleep(1)
    check("container becomes healthy", state == "running healthy", state)
    if FAILED:
        raise SystemExit(docker("logs", NAME).stderr)

    print("access")
    auth = {"X-ShellSniffer-Token": TOKEN}
    check("API without token -> 401", call("/api/status")[0] == 401)
    check("API with wrong token -> 401", call("/api/status", {"X-ShellSniffer-Token": "x"})[0] == 401)
    check("forged X-Forwarded-For does not help", call("/api/status", {"X-Forwarded-For": "127.0.0.1"})[0] == 401)
    check("web UI without token -> hint", call("/")[0] == 401)
    s, _, h = call(f"/?token={TOKEN}")
    cookie = h.get("set-cookie", "")
    check("sign-in sets a cookie and redirects", s == 303 and h.get("location") == "/" and "HttpOnly" in cookie, cookie)
    session = {"Cookie": cookie.split(";")[0]}
    check("web UI and API with cookie", call("/", session)[0] == 200 and call("/api/status", session)[0] == 200)

    print("capture")
    s, _, _ = call("/api/events", auth, {"command": "docker compose up -d", "output": "Started", "shell": "pwsh",
                                         "host": "TEST", "session": "s1", "cwd": "/work"})
    check("hook report is stored", s == 200)
    check("search finds it", "docker" in call("/api/search?q=compose", session)[1])
    docker("restart", NAME)
    BASE = "http://" + docker("port", NAME, "8765").stdout.split()[0]
    for _ in range(30):
        try:
            if call("/api/status", auth)[0] == 200:
                break
        except OSError:
            pass
        time.sleep(0.5)
    check("still there after a restart", "docker" in call("/api/search?q=compose", session)[1])

    check("time zone from TZ", python("import time; print(time.strftime('%z'))") == "+0900")

    print("hardening")
    check("runs as user 65532", python("import os; print(os.getuid(), os.getgid())") == "65532 65532")
    check("no shell in the image", docker("exec", NAME, "sh", "-c", "true", ok=False).returncode != 0
          and python("import os; print(any(os.path.exists(p) for p in ('/bin/sh', '/bin/bash', '/bin/busybox')))") == "False")
    check("no package manager", python("import shutil; print([p for p in ('apt', 'apt-get', 'dpkg', 'apk', 'pip', 'uv') if shutil.which(p)])") == "[]")
    check("code is not writable", python("import os; print(os.access('/app/shellsniffer', os.W_OK), os.access('/app', os.W_OK))") == "False False")
    caps = python("print([l.split()[1] for l in open('/proc/1/status') if l.startswith(('CapEff', 'CapBnd', 'NoNewPrivs'))])")
    check("no capabilities, no new privileges", caps == "['0000000000000000', '0000000000000000', '1']", caps)
finally:
    docker("rm", "-f", "-v", NAME, ok=False)

print()
print(f"{len(FAILED)} check(s) FAILED: " + "; ".join(FAILED) if FAILED else "all checks passed")
sys.exit(1 if FAILED else 0)

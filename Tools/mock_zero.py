#!/usr/bin/env python3
"""Loopback-only test double. Start via Tools/test.sh, never on a device.

Only runner-issued credentials unlock the local test PTY and filesystem.
Paired dummy clients cannot open a host shell. F10 simulates a dropped socket.
"""
from email.message import Message
from http.cookies import SimpleCookie
import secrets
import asyncio, base64, email, fcntl, hashlib, json, os, pty, struct, subprocess, sys, tempfile, termios, urllib.parse

TOKEN = os.environ.get("ZERO_MOCK_KEY", "")
if len(TOKEN) != 48 or any(c not in "0123456789abcdef" for c in TOKEN):
    sys.exit("Invalid fixture key. Start the mock via Tools/test.py.")
PORT, LOG = int(sys.argv[1]), open(sys.argv[2], "w", buffering=1)
W, H = 320, 170
MODE = sys.argv[3] if len(sys.argv) > 3 else "legacy"
SESSION = "zd_token" if MODE == "legacy" else "zd_session"
PAIR_KEY = secrets.token_hex(24)
OWNER = secrets.token_hex(16)
polls = 0
viewers = 0


def band(y0, n, colour):
    return struct.pack("<BHHHHB", 2, W, H, y0, n, 0) + struct.pack("<H", colour) * (n * W)


def frame(op, data):
    if len(data) < 126:
        head = bytes([0x80 | op, len(data)])
    elif len(data) < 65536:
        head = bytes([0x80 | op, 126]) + struct.pack(">H", len(data))
    else:
        head = bytes([0x80 | op, 127]) + struct.pack(">Q", len(data))
    return head + data


async def screen(r, w):
    """0.4.2 can replay one stale frame and stall until a second viewer arrives."""
    global viewers
    frozen = viewers == 0
    viewers += 1
    try:
        await serve(r, w, frozen)
    except ConnectionError:
        # The client closed while a reply was being written. asyncio then drops its buffered close frame.
        print("close", file=LOG)
    finally:
        viewers -= 1


async def serve(r, w, frozen):
    w.write(frame(2, band(0, H, 0x001F)))
    row = 0
    while True:
        a, b = await r.readexactly(2)
        op, n = a & 15, b & 127
        if n == 126:
            n = struct.unpack(">H", await r.readexactly(2))[0]
        mask = await r.readexactly(4)
        data = bytes(c ^ mask[i % 4] for i, c in enumerate(await r.readexactly(n)))
        if op == 8:
            print("close", file=LOG)
            return
        if op == 9:
            print("ping", file=LOG)
            w.write(frame(10, data))
        elif op == 1:
            m = json.loads(data)
            if m["c"] == 766:
                print("pulse", file=LOG)
                continue
            print(f"key {m['c']} {m['v']}", file=LOG)
            if m["c"] == 68 and m["v"] == 1:
                w.transport.abort()
                return
            row = (row + 1) % H
            if not frozen:
                w.write(frame(2, band(row, 1, 0xFFFF)))


FAKE_NMCLI = """#!/bin/sh
if [ "$2" = show ]; then [ "$4" = "Known café" ]; exit; fi
case "$*" in *forbidden*) echo "Error: Failed to add connection: Insufficient privileges $*" >&2; exit 4;; esac
for a in "$@"; do printf "[%s]" "$a" >> "$NMCLI_LOG"; done
echo >> "$NMCLI_LOG"
"""


# Read the dummy password from stdin, record only the command arguments.
FAKE_SUDO = """#!/bin/sh
echo "$*" >> "$NMCLI_LOG.sudo"
IFS= read -r w
[ "$w" = "secrét 'horse\\" staple" ] || { echo "Sorry, try again." >&2; exit 1; }
[ "$1 $2 $3" = "-S -k -p" ] || exit 2
shift 4
exec "$@"
"""


async def term(r, w):
    """A local PTY with fake nmcli and sudo, accessible only to the test runner."""
    tmp = tempfile.mkdtemp()
    with open(tmp + "/nmcli", "w") as f:
        f.write(FAKE_NMCLI)
    os.chmod(tmp + "/nmcli", 0o755)
    with open(tmp + "/sudo", "w") as f:
        f.write(FAKE_SUDO)
    os.chmod(tmp + "/sudo", 0o755)
    env = {"PATH": tmp + ":/usr/bin:/bin", "NMCLI_LOG": sys.argv[2] + ".nmcli", "PS1": "$ ", "TERM": "xterm", "LC_ALL": "en_US.UTF-8"}
    m, s = pty.openpty()
    p = subprocess.Popen(["/bin/bash", "--norc", "--noprofile", "-i"], stdin=s, stdout=s, stderr=s, cwd=tmp, env=env, start_new_session=True)
    os.close(s)
    loop = asyncio.get_running_loop()

    def out():
        try:
            d = os.read(m, 4096)
        except OSError:
            d = b""
        if not d:
            loop.remove_reader(m)
            w.close()
            return
        with open(sys.argv[2] + ".term", "ab") as f:
            f.write(d)
        w.write(frame(2, d))

    loop.add_reader(m, out)
    try:
        while True:
            a, b = await r.readexactly(2)
            n = b & 127
            if n == 126:
                n = struct.unpack(">H", await r.readexactly(2))[0]
            mask = await r.readexactly(4)
            data = bytes(c ^ mask[i % 4] for i, c in enumerate(await r.readexactly(n)))
            if a & 15 == 8:
                return
            if a & 15 == 2:
                os.write(m, data)
            elif a & 15 == 1:
                z = json.loads(data)
                fcntl.ioctl(m, termios.TIOCSWINSZ, struct.pack("HHHH", z["rows"], z["cols"], 0, 0))
            elif a & 15 == 9:
                w.write(frame(10, data))
    finally:
        loop.remove_reader(m)
        os.close(m)
        p.kill()
        p.wait()


DISK = os.path.realpath(tempfile.mkdtemp())
HOME = "/home/pi"
os.makedirs(DISK + HOME)


def disk_path(path):
    resolved = os.path.realpath(os.path.join(DISK, path.lstrip("/")))
    if os.path.commonpath([resolved, DISK]) != DISK:
        raise ValueError("Invalid fixture path")
    return resolved


def files(path, target, hd, body):
    """Isolated filesystem. Like Go, discard query parameters with raw semicolons."""
    q = dict(urllib.parse.parse_qsl("&".join(p for p in target.partition("?")[2].split("&") if ";" not in p)))
    if path == "/api/fs/list":
        d = q.get("path") or HOME
        if not os.path.isdir(disk_path(d)):
            return 404, {"error": "no such file or directory"}
        out = []
        for n in sorted(os.listdir(disk_path(d))):
            full = os.path.join(d, n)
            e = {"name": n, "path": full, "dir": os.path.isdir(disk_path(full)), "size": os.path.getsize(disk_path(full)), "modified": "2026-12-31T02:38:11.123456789+01:00"}
            if n.startswith("."):
                e["hidden"] = True
            out.append(e)
        return 200, {"path": d, "entries": out}
    if path == "/api/fs/upload":
        d = q.get("dir") or HOME
        msg = email.message_from_bytes(b"Content-Type: " + hd["content-type"].encode() + b"\r\n\r\n" + body)
        saved = []
        for part in msg.walk():
            if not isinstance(part, Message) or part.is_multipart():
                continue
            head = part.as_bytes().split(b"\n\n")[0].decode("utf-8", "surrogateescape")
            name = head.split('filename="')[1].split('"\n')[0].replace('\\"', '"').replace("\\\\", "\\")
            data = part.get_payload(decode=True)
            if name != os.path.basename(name) or not isinstance(data, bytes):
                return 400, {"error": "invalid upload"}
            with open(disk_path(os.path.join(d, name)), "wb") as f:
                f.write(data)
            saved.append(os.path.join(d, name))
        return 200, {"saved": saved}
    m = json.loads(body)
    print("fs " + m["op"], file=LOG)
    p = disk_path(m["path"])
    if m["op"] == "mkdir":
        if os.path.exists(p):
            return 409, {"error": "file exists"}
        os.mkdir(p)
    elif m["op"] == "rename":
        if os.path.lexists(disk_path(m["to"])):
            return 409, {"error": "file already exists"}
        os.rename(p, disk_path(m["to"]))
    elif m["op"] == "trash":
        if p.endswith("usb"):
            return 409, {"error": "cannot move to trash", "code": "cross_device"}
        os.rename(p, tempfile.mkdtemp() + "/x")
    else:
        return 400, {"error": "unknown op"}
    return 200, {"ok": True}


STORE = {"source": "github", "apps": [
    {"id": "a1", "package": "doom", "title": "Freedoom", "summary": "Game", "description": "Description", "categories": ["Games"], "author": "WAWYC",
     "version": "0.1.7", "updated_at": "2026-12-01T05:27:44+00:00", "license": "GPL", "source_repo": "https://example.com/x",
     "permissions": {"network": True, "camera": False}, "icon": "/api/store/asset?u=https%3A%2F%2Fcardputer.cc%2Fa+b.png",
     "screenshots": ["/api/store/asset?u=x"], "size": 1234},
    {"id": "a2", "package": "zerodesk-cp0", "title": "ZeroDesk", "categories": None, "permissions": None, "screenshots": None,
     "icon": "", "version": "0.5.0", "size": 1, "installed": "0.4.2", "update": True},
    {"title": "no id"}]}


async def install(w, body, reply):
    """Same lines as agent/store.go. The password is never logged."""
    m = json.loads(body)
    if m["id"] == "echo500":
        return reply(500, {"error": "sudo: " + m["password"]})
    if m["id"] not in ("ok", "bad", "cut", "echo"):
        return reply(409, {"error": "another app is being installed"}) if m["id"] == "busy" else reply(404, {"error": "no such app"})
    if m["password"] != "secrét \"horse\\":
        return reply(403, {"error": "wrong password", "need_password": True})
    w.write(b"HTTP/1.1 200 X\r\nContent-Type: text/plain; charset=utf-8\r\nTransfer-Encoding: chunked\r\n\r\n")
    lines = ["[download] 0", "[download] 50", "[download] 100"]
    if m["id"] == "ok":
        lines += ["processing: install: doom", "status: doom: unpacked", "processing: configure: doom", "status: doom: installed", "", "[exit] 0"]
    elif m["id"] == "bad":
        lines += ["Reading package lists...", "E: Unable to locate package libfoo", "", "[exit] exit status 100"]
    elif m["id"] == "echo":
        # A control character must not hide the password from masking.
        lines += ["E: sudo: " + m["password"], "E: sudo: " + m["password"][:2] + "\x1b" + m["password"][2:], "[exit] 1"]
    for l in lines:
        b = (l + "\n").encode()
        w.write(b"%x\r\n%s\r\n" % (len(b), b))
        await w.drain()
        await asyncio.sleep(0.02)
    if m["id"] != "cut":
        w.write(b"0\r\n\r\n")


async def handle(r, w):
    global polls
    try:
        head = (await r.readuntil(b"\r\n\r\n")).decode().split("\r\n")
        method, target, _ = head[0].split(" ")
        hd = {k.lower(): v.strip() for k, _, v in (l.partition(":") for l in head[1:] if l)}
        body = await r.readexactly(int(hd.get("content-length", 0)))
        path = target.split("?")[0]
        cookies = SimpleCookie(hd.get("cookie", ""))
        auth = cookies[SESSION].value if SESSION in cookies else ""
        runner = secrets.compare_digest(auth, TOKEN)
        ok = runner or secrets.compare_digest(auth, PAIR_KEY)

        def reply(status, obj, extra=""):
            b = json.dumps(obj).encode()
            w.write(f"HTTP/1.1 {status} X\r\nContent-Type: application/json\r\nContent-Length: {len(b)}\r\n{extra}Connection: close\r\n\r\n".encode() + b)

        if path == "/api/pair/start" and method == "POST":
            polls = 0
            start = {"id": "abc", "code": "0427", "expiresIn": 60}
            extra = ""
            if MODE != "legacy":
                start["confirm"] = MODE
                extra = (f"Set-Cookie: pair_owner={OWNER}; Path=/api/pair/; HttpOnly; SameSite=Strict\r\n"
                         f"Set-Cookie: pair_owner={OWNER}; Path=/qr/; HttpOnly; SameSite=Lax\r\n")
            reply(200, start, extra)
        elif path == "/api/pair/status" and method == "GET":
            polls += 1
            if urllib.parse.parse_qs(target.partition("?")[2]).get("id") != ["abc"] or polls > 3:
                reply(200, {"state": "expired"})
            elif polls < 3:
                reply(200, {"state": "waiting"})
            else:
                age = 31536000 if MODE == "legacy" else 2592000
                headers = f"Set-Cookie: {SESSION}={PAIR_KEY}; Path=/; Max-Age={age}; HttpOnly; SameSite=Strict\r\n"
                if MODE != "legacy":
                    headers += ("Set-Cookie: zd_token=; Path=/; Max-Age=0; HttpOnly\r\n"
                                "Set-Cookie: notice=; Path=/; Max-Age=0; HttpOnly\r\n")
                reply(200, {"state": "approved"}, headers)
        elif path == "/api/pair/cancel" and method == "POST":
            polls = 4
            if target.partition("?")[2] == "id=abc":
                print("pair-cancel id=abc", file=LOG)
            reply(200, {"ok": True})
        elif path.startswith(("/api/sys", "/api/apps/home", "/api/fs/", "/api/store/", "/ws/")) and not ok:
            reply(401, {"error": "unauthorized"})
        elif (path == "/ws/term" or path.startswith("/api/fs/")) and not runner:
            reply(403, {"error": "test runner only"})
        elif path == "/api/sys" and method == "GET":
            reply(200, {"hostname": "my-zero", "uptimeSec": 42, "memTotalMB": 512, "memAvailMB": 128,
                        "diskTotal": 32000000000, "diskFree": 8000000000, "tempC": 40.0})
        elif path == "/fixture/redirect":
            reply(302, {}, "Location: /api/sys\r\n")
        elif path == "/fixture/huge":
            w.write(b"HTTP/1.1 200 X\r\nContent-Type: application/json\r\nConnection: close\r\n\r\n")
            for _ in range(64):
                w.write(b" " * (1 << 20))
                await w.drain()
            print("huge sent", file=LOG)
            w.write(b"{}")
        elif path == "/fixture/slow":
            # Always active, never finished within a reasonable time.
            w.write(b"HTTP/1.1 200 X\r\nContent-Type: application/json\r\nConnection: close\r\n\r\n")
            for _ in range(45):
                w.write(b" ")
                await w.drain()
                await asyncio.sleep(1)
            w.write(b"{}")
        elif path == "/api/apps/home":
            reply(200, {"stopped": False})
        elif path == "/api/fs/get":
            p = disk_path(dict(urllib.parse.parse_qsl(target.partition("?")[2]))["path"])
            if os.path.isfile(p):
                b = open(p, "rb").read()
                w.write(f"HTTP/1.1 200 X\r\nContent-Type: text/html\r\nContent-Disposition: attachment\r\nContent-Length: {len(b)}\r\nConnection: close\r\n\r\n".encode() + b)
            else:
                reply(404, {"error": "no such file or directory"})
        elif path.startswith("/api/fs/"):
            reply(*files(path, target, hd, body))
        elif path == "/api/store/catalog":
            reply(200, STORE)
        elif path == "/api/store/install":
            await install(w, body, reply)
        elif path == "/ws/term":
            key = base64.b64encode(hashlib.sha1((hd["sec-websocket-key"] + "258EAFA5-E914-47DA-95CA-C5AB0DC85B11").encode()).digest()).decode()
            w.write(f"HTTP/1.1 101 X\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Accept: {key}\r\n\r\n".encode())
            await term(r, w)
        elif path == "/ws/screen":
            print("open", file=LOG)
            key = base64.b64encode(hashlib.sha1((hd["sec-websocket-key"] + "258EAFA5-E914-47DA-95CA-C5AB0DC85B11").encode()).digest()).decode()
            w.write(f"HTTP/1.1 101 X\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Accept: {key}\r\n\r\n".encode())
            await screen(r, w)
        else:
            b = b"<!doctype html><title>ZeroDesk</title>"
            w.write(f"HTTP/1.1 200 X\r\nContent-Type: text/html\r\nContent-Length: {len(b)}\r\nConnection: close\r\n\r\n".encode() + b)
        await w.drain()
    except (asyncio.IncompleteReadError, ConnectionError):
        pass
    finally:
        w.close()


async def main():
    async with await asyncio.start_server(handle, "127.0.0.1", PORT) as s:
        print(s.sockets[0].getsockname()[1], flush=True)
        await s.serve_forever()

asyncio.run(main())

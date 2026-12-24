# Background helper for the Patternflow norns mod. Started by mod.lua.
#
#  - Patternflow sends OSC to port 9000, norns listens on 10111:
#    pass those messages across.
#  - mod.lua sends knob positions to port 9002: hold a WebSocket to
#    Patternflow's audio-react port (81) and stream them.
#  - mod.lua also sends the commands below to port 9002: find a
#    Patternflow, switch AUD on, install and show a pattern.
#
# Standard library only. Log: /tmp/patternflow-relay.log
import base64
import fcntl
import json
import os
import queue
import signal
import socket
import struct
import sys
import termios
import threading
import time
import urllib.parse
import urllib.request

NORNS = ("127.0.0.1", 10111)
WS_PORT = 81
PF_PORT = 9001
ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..")
FOLDERS = {"norns_arc": "arc", "norns_spectrum": "spectrum"}  # our patterns
MAX_UNSENT = 200  # bytes, about four frames: drop rather than fall behind


def stop_older_copies():
    own = os.fsencode(sys.argv[0])
    for pid in filter(str.isdigit, os.listdir("/proc")):
        if int(pid) == os.getpid():
            continue
        try:
            with open("/proc/%s/cmdline" % pid, "rb") as f:
                argv = f.read().split(b"\0")
            path = argv[1] if len(argv) > 1 else b""
            if path == own or path.endswith(b"patternflow/lib/relay.py"):
                os.kill(int(pid), signal.SIGTERM)
        except OSError:
            pass


def bind(host, port):
    s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    for attempt in range(20):
        try:
            s.bind((host, port))
            return s
        except OSError:
            if attempt == 19:
                raise
            time.sleep(0.25)


def pad(b):
    return b + b"\0" * (4 - len(b) % 4)


def osc_strings(data):
    """Read '/path ,ss a b' and return (path, [a, b])."""
    parts, off = [], 0
    while off < len(data):
        end = data.index(b"\0", off)
        parts.append(data[off:end].decode("utf-8"))
        off = end + 4 - end % 4
    return parts[0], parts[2:]


def osc_message(path, *args):
    """An OSC message with string and int arguments."""
    tags = "," + "".join("i" if isinstance(a, int) else "s" for a in args)
    msg = pad(path.encode()) + pad(tags.encode())
    for a in args:
        msg += struct.pack(">i", a) if isinstance(a, int) else pad(a.encode())
    return msg


def tell(path, *args):
    out.sendto(osc_message("/patternflow/" + path, *args), NORNS)


def ws_frame(payload, opcode=1):
    mask = os.urandom(4)
    body = bytes(c ^ mask[i % 4] for i, c in enumerate(payload))
    return bytes([0x80 | opcode, 0x80 | len(payload)]) + mask + body


def ws_open(ip):
    s = socket.create_connection((ip, WS_PORT), timeout=3)
    try:
        s.setsockopt(socket.IPPROTO_TCP, socket.TCP_NODELAY, 1)
        key = base64.b64encode(os.urandom(16)).decode()
        s.sendall((
            "GET / HTTP/1.1\r\nHost: %s:%d\r\nUpgrade: websocket\r\n"
            "Connection: Upgrade\r\nSec-WebSocket-Key: %s\r\n"
            "Sec-WebSocket-Version: 13\r\n\r\n" % (ip, WS_PORT, key)).encode())
        reply = b""
        while b"\r\n\r\n" not in reply:
            chunk = s.recv(512)
            if not chunk:
                raise OSError("closed during handshake")
            reply += chunk
        if b" 101 " not in reply.split(b"\r\n")[0]:
            raise OSError("not a websocket: %r" % reply[:60])
        s.settimeout(1)
        return s
    except Exception:
        s.close()
        raise


def unsent(s):
    """Bytes still waiting to leave a socket. Linux only."""
    return struct.unpack("i", fcntl.ioctl(s, termios.TIOCOUTQ, b"\0" * 4))[0]


def ws_send(s, text):
    if unsent(s) <= MAX_UNSENT:
        s.sendall(ws_frame(text.encode()))


def ws_drain(s):
    """Answer pings, notice a close."""
    s.setblocking(False)
    try:
        data = s.recv(1024)
        if not data or data[0] & 15 == 8:
            raise OSError("closed by Patternflow")
        if data[0] & 15 == 9:
            s.sendall(ws_frame(data[2:2 + (data[1] & 127)], 10))
    except BlockingIOError:
        pass
    finally:
        s.settimeout(1)


def forward(rx, state):
    """Pass on what our Patternflow says; anyone's, while searching."""
    while True:
        try:
            data, sender = rx.recvfrom(2048)
            ours = state["only"] in (None, sender[0])
            if ours and data.startswith(b"/patternflow/"):
                out.sendto(data, NORNS)
        except OSError:
            time.sleep(0.1)  # e.g. norns restarting


def is_address(text):
    try:
        socket.inet_aton(text)
        return text.count(".") == 3
    except OSError:
        return False


def own_addresses():
    """This norns' address on each network it is on. Linux only."""
    found = []
    s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    for _, name in socket.if_nameindex():
        try:  # 0x8915 is SIOCGIFADDR
            reply = fcntl.ioctl(s, 0x8915, struct.pack("256s", name.encode()[:15]))
            found.append(socket.inet_ntoa(reply[20:24]))
        except OSError:
            pass  # not connected
    s.close()
    return [ip for ip in found if not ip.startswith("127.")]


def find():
    """Ping every address nearby. A Patternflow answers with its own."""
    ping = osc_message("/patternflow/ping")
    networks = own_addresses()
    if not networks:
        raise OSError("no network")
    for own in networks:
        base = own.rsplit(".", 1)[0]
        for i in range(1, 255):
            ip = "%s.%d" % (base, i)
            if ip != own:
                try:
                    out.sendto(ping, (ip, PF_PORT))
                except OSError:
                    pass
                time.sleep(0.002)


def http(ip, path, method="GET", body=None, headers={}, timeout=8):
    # Patternflow serves one connection at a time
    with http_lock:
        req = urllib.request.Request(
            "http://%s%s" % (ip, path), data=body, method=method, headers=headers)
        with urllib.request.urlopen(req, timeout=timeout) as r:
            return json.loads(r.read().decode("utf-8"))


def aud_on(ip):
    reply = http(ip, "/api/audio", "POST", b"on=1",
                 {"Content-Type": "application/x-www-form-urlencoded"})
    if not reply.get("audioRuntime"):
        raise OSError("AUD stayed off")


def install(ip, slug):
    print("installing", slug, flush=True)
    for ext, last in (("json", "0"), ("pfm", "1")):
        name = "%s.%s" % (slug, ext)
        with open(os.path.join(ROOT, FOLDERS[slug], name), "rb") as f:
            http(ip, "/api/patterns", "PUT", f.read(), {
                "Content-Type": "application/octet-stream",
                "X-PF-Name": name, "X-PF-Last": last}, timeout=20)


def find_pattern(ip, name, slug):
    for p in http(ip, "/api/patterns")["patterns"]:
        if (p["module"] == slug) if slug else (p["name"] == name):
            return p["index"]
    return None


def show(ip, name, slug, state):
    """Show a pattern. With a slug it is one of ours: install it if needed."""
    index = find_pattern(ip, name, slug)
    if index is None and slug:
        state["paused"] = True  # leave Patternflow free to take the upload
        try:
            install(ip, slug)
        finally:
            state["paused"] = False
        for _ in range(10):  # it rescans its storage after an upload
            time.sleep(0.5)
            index = find_pattern(ip, name, slug)
            if index is not None:
                break
        else:
            raise OSError("install failed")
    # a visual that has gone, or was never seen: move on to the next one
    query = {"step": 1} if index is None else {"index": index}
    http(ip, "/api/patterns/select?" + urllib.parse.urlencode(query))


def work(jobs, state):
    """Carry out the slow commands, one at a time."""
    while True:
        path, args = jobs.get()
        problem = ""
        try:
            if path == "/find":
                find()
                continue  # the answer is Patternflow's own
            if path == "/aud":
                aud_on(args[0])
                state["aud"] = True
            elif path == "/show":
                ip, name, slug = args
                show(ip, name, None if slug == "-" else slug, state)
        except Exception as e:  # tell the menu whatever it was
            print("%s: %r" % (path, e), flush=True)
            problem = str(e) if type(e) is OSError and e.errno is None else "failed, see log"
        tell("done", problem)


def watch_switch(state):
    """Ask the panel now and then whether its AUD switch is on."""
    while True:
        ip = state["ip"]
        if ip and not state["paused"]:
            try:
                state["aud"] = http(ip, "/api/audio", timeout=4)["audioRuntime"] is not False
            except (OSError, ValueError, KeyError):
                pass
        time.sleep(5)


def receive(rx, jobs, state):
    """Wait for the mod. Returns the newest knob positions, or None."""
    frame = None
    try:
        data = rx.recv(512)
        rx.setblocking(False)
        while True:
            try:
                path, args = osc_strings(data)
                if path == "/lanes":
                    frame = args  # only the newest position matters
                else:
                    tell("relay", path)
                    if path == "/use":
                        state["only"] = args[0] if is_address(args[0]) else None
                    else:
                        if path == "/find":
                            state["only"] = None
                        jobs.put((path, args))
            except (ValueError, IndexError):
                pass  # not a message of ours
            data = rx.recv(512)
    except OSError:  # nothing (more) waiting
        return frame
    finally:
        rx.settimeout(1)


def stream(rx, jobs, state):
    ws, retry_at, report_at, last, lanes_at = None, 0, 0, "", 0
    rx.settimeout(1)
    while True:
        frame = receive(rx, jobs, state)
        now = time.time()
        if frame:
            lanes_at = now
        elif now - lanes_at < 1:
            continue  # a command on its own
        try:
            if frame is None:  # script stopped: hand the knobs back
                state["ip"] = None
                if ws:
                    ws_send(ws, "off")
                    ws.sendall(ws_frame(b"", 8))
                    ws.close()
                    ws = None
                continue
            ip, text = frame
            if state["paused"]:
                continue
            if ws and ip != state["ip"]:
                ws.close()
                ws = None
            state["ip"] = ip
            if ws is None and now >= retry_at:
                retry_at = now + 3
                ws = ws_open(ip)
                print("streaming to", ip, flush=True)
            if ws:
                ws_drain(ws)
                ws_send(ws, text)
            last = ""
        except OSError as e:
            if str(e) != last:
                last = str(e)
                print("visuals:", last, flush=True)
            if ws:
                ws.close()
                ws = None
        if now >= report_at:
            report_at = now + 1
            tell("visuals", 0 if ws is None else 1 if state["aud"] else 2)


http_lock = threading.Lock()

if __name__ == "__main__":
    out = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    stop_older_copies()
    from_panel = bind("0.0.0.0", 9000)
    from_mod = bind("127.0.0.1", 9002)
    print("relay running", flush=True)
    # ip: being streamed to. only: whose messages to pass on, None for any.
    state = {"ip": None, "only": None, "aud": True, "paused": False}
    jobs = queue.Queue()
    for target, args in ((forward, (from_panel, state)), (work, (jobs, state)),
                         (watch_switch, (state,))):
        threading.Thread(target=target, args=args, daemon=True).start()
    stream(from_mod, jobs, state)

# Background helper for the Patternflow norns mod. Started by mod.lua.
#
#  - Patternflow sends OSC to port 9000, norns listens on 10111:
#    pass those messages across.
#  - mod.lua sends knob positions to port 9002: hold a WebSocket to
#    Patternflow's audio-react port (81) and stream them.
#
# Standard library only. Log: /tmp/patternflow-relay.log
import base64
import fcntl
import os
import signal
import socket
import struct
import sys
import termios
import threading
import time
import urllib.request

NORNS = ("127.0.0.1", 10111)
WS_PORT = 81
API = "http://%s/api/audio"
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
    """Read '/path ,ss a b' and return [a, b], or None."""
    out, off = [], 0
    while off < len(data):
        end = data.index(b"\0", off)
        out.append(data[off:end].decode("ascii"))
        off = end + 4 - end % 4
    return out[2:] if out[:2] == ["/lanes", ",ss"] else None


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


def ws_send(s, text):
    unsent = struct.unpack("i", fcntl.ioctl(s, termios.TIOCOUTQ, b"\0" * 4))[0]
    if unsent <= MAX_UNSENT:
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


def report(state):
    # 0 no connection, 1 driving, 2 connected but AUD is off on the panel
    msg = pad(b"/patternflow/visuals") + pad(b",i") + struct.pack(">i", state)
    out.sendto(msg, NORNS)


def forward(rx):
    while True:
        try:
            data, _ = rx.recvfrom(2048)
            if data.startswith(b"/patternflow/"):
                out.sendto(data, NORNS)
        except OSError:
            time.sleep(0.1)  # e.g. norns restarting


def watch_switch(state):
    """Ask the panel now and then whether its AUD switch is on."""
    while True:
        ip = state["ip"]
        if ip:
            try:
                with urllib.request.urlopen(API % ip, timeout=4) as r:
                    state["aud"] = b'"audioRuntime":false' not in r.read()
            except (OSError, ValueError):
                pass
        time.sleep(5)


def stream(rx):
    state = {"ip": None, "aud": True}
    threading.Thread(target=watch_switch, args=(state,), daemon=True).start()
    ws, retry_at, report_at, last = None, 0, 0, ""
    rx.settimeout(1)
    while True:
        frame = None
        try:
            frame = osc_strings(rx.recv(256))
            rx.setblocking(False)
            while True:  # only the newest position matters
                frame = osc_strings(rx.recv(256)) or frame
        except (BlockingIOError, socket.timeout):
            pass
        except (OSError, ValueError):
            continue
        finally:
            rx.settimeout(1)
        now = time.time()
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
            report(0 if ws is None else 1 if state["aud"] else 2)


if __name__ == "__main__":
    out = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    stop_older_copies()
    from_panel = bind("0.0.0.0", 9000)
    from_mod = bind("127.0.0.1", 9002)
    print("relay running", flush=True)
    threading.Thread(target=forward, args=(from_panel,), daemon=True).start()
    stream(from_mod)
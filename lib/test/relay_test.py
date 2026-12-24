# Runs relay.py's parts against a pretend Patternflow. From the repository:
#   python3 lib/test/relay_test.py
import http.server
import json
import os
import queue
import socket
import sys
import threading
import time
import unittest

sys.dont_write_bytecode = True
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), ".."))
import relay

if not sys.platform.startswith("linux"):
    relay.unsent = lambda s: 0


class Panel(http.server.BaseHTTPRequestHandler):
    def log_message(self, *a):
        pass

    def answer(self, obj, code=200):
        body = json.dumps(obj).encode()
        self.send_response(code)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self):
        p = self.server
        if self.path == "/api/patterns":
            self.answer({"patterns": [
                {"index": i, "name": n, "module": m}
                for i, (n, m) in enumerate(p.patterns)]})
        elif self.path == "/api/audio":
            self.answer({"audioRuntime": p.aud})
        else:
            p.selected.append(self.path.split("?")[1])
            self.answer({"ok": True})

    def do_POST(self):
        body = self.rfile.read(int(self.headers["Content-Length"]))
        self.server.aud = body == b"on=1"
        self.answer({"ok": True, "audioRuntime": self.server.aud})

    def do_PUT(self):
        p = self.server
        name = self.headers["X-PF-Name"]
        p.files[name] = self.rfile.read(int(self.headers["Content-Length"]))
        p.order.append((name, self.headers["X-PF-Last"]))
        if p.refuse:
            return self.answer({"ok": False}, 400)
        if name.endswith(".pfm"):
            p.patterns.append((name[:-4], name[:-4]))
        self.answer({"ok": True})


def udp():
    s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    s.bind(("127.0.0.1", 0))
    s.settimeout(3)
    return s


class RelayTest(unittest.TestCase):
    def setUp(self):
        self.norns = udp()
        relay.NORNS = self.norns.getsockname()
        relay.out = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        self.panel = http.server.HTTPServer(("127.0.0.1", 0), Panel)
        p = self.panel
        p.patterns, p.files, p.order = [("Origin", None), ("Wave", "wave")], {}, []
        p.selected, p.aud, p.refuse = [], False, False
        threading.Thread(target=p.serve_forever, daemon=True).start()
        self.ip = "127.0.0.1:%d" % p.server_port
        self.state = {"ip": None, "only": None, "aud": False, "paused": False}
        self.jobs = queue.Queue()
        threading.Thread(target=relay.work, args=(self.jobs, self.state),
                         daemon=True).start()

    def tearDown(self):
        self.panel.shutdown()
        self.panel.server_close()
        self.norns.close()
        relay.out.close()

    def heard(self):
        path, args = relay.osc_strings(self.norns.recv(2048))
        return path, args

    def test_message_round_trip(self):
        for text in ("a", "abc", "abcd", "caf\u00e9"):
            self.assertEqual(relay.osc_strings(relay.osc_message("/x", text, "b")),
                             ("/x", [text, "b"]))

    def test_aud_on(self):
        self.jobs.put(("/aud", [self.ip]))
        self.assertEqual(self.heard(), ("/patternflow/done", [""]))
        self.assertTrue(self.panel.aud and self.state["aud"])

    def test_show_installs_once(self):
        for _ in range(2):
            self.jobs.put(("/show", [self.ip, "Norns Arc", "norns_arc"]))
            self.assertEqual(self.heard()[1], [""])
        self.assertEqual(self.panel.order,
                         [("norns_arc.json", "0"), ("norns_arc.pfm", "1")])
        with open(os.path.join(relay.ROOT, "arc", "norns_arc.pfm"), "rb") as f:
            self.assertEqual(self.panel.files["norns_arc.pfm"], f.read())
        self.assertEqual(self.panel.selected, ["index=2", "index=2"])
        self.assertFalse(self.state["paused"])

    def test_each_pattern_installs_separately(self):
        for slug in ("norns_arc", "norns_spectrum"):
            self.jobs.put(("/show", [self.ip, slug, slug]))
            self.assertEqual(self.heard()[1], [""])
        self.assertEqual(self.panel.selected, ["index=2", "index=3"])

    def test_bundled_patterns_are_whole(self):
        for slug, folder in relay.FOLDERS.items():
            path = os.path.join(relay.ROOT, folder, slug)
            with open(path + ".json") as f:
                size = json.load(f)["size"]
            self.assertEqual(os.path.getsize(path + ".pfm"), size)

    def test_show_visual_or_next(self):
        self.jobs.put(("/show", [self.ip, "Wave", "-"]))
        self.heard()
        self.jobs.put(("/show", [self.ip, "Gone", "-"]))
        self.heard()
        self.assertEqual(self.panel.selected, ["index=1", "step=1"])

    def test_refused_upload_is_reported(self):
        self.panel.refuse = True
        self.jobs.put(("/show", [self.ip, "Norns Arc", "norns_arc"]))
        self.assertEqual(self.heard()[1], ["failed, see log"])
        self.assertFalse(self.state["paused"])

    def test_find_pings_the_network(self):
        panel = udp()
        relay.PF_PORT = panel.getsockname()[1]
        relay.own_addresses = lambda: ["127.0.0.9"]
        self.jobs.put(("/find", ["-"]))
        self.assertEqual(relay.osc_strings(panel.recv(256))[0], "/patternflow/ping")
        panel.close()

    def test_receive_keeps_newest_and_all_commands(self):
        rx = udp()
        rx.settimeout(1)
        for m in (("/lanes", "1.2.3.4", "a=1"), ("/use", "10.0.0.7"), ("/find", "-"),
                  ("/lanes", "1.2.3.4", "a=2")):
            relay.out.sendto(relay.osc_message(*m), rx.getsockname())
        time.sleep(0.1)
        jobs = queue.Queue()
        self.assertEqual(relay.receive(rx, jobs, self.state), ["1.2.3.4", "a=2"])
        self.assertEqual(jobs.get_nowait()[0], "/find")
        self.assertIsNone(self.state["only"])  # lanes don't end a search
        self.assertEqual(self.heard(), ("/patternflow/relay", ["/use"]))
        self.assertEqual(self.heard(), ("/patternflow/relay", ["/find"]))
        self.assertIsNone(relay.receive(rx, jobs, self.state))
        rx.close()

    def test_stream_survives_commands_and_lets_go(self):
        """Positions reach the WebSocket; it closes a second after they stop."""
        server = socket.socket()
        server.bind(("127.0.0.1", 0))
        server.listen(5)
        relay.WS_PORT = server.getsockname()[1]
        opened, texts, closed = [], [], threading.Event()

        def serve():
            c, _ = server.accept()
            opened.append(1)
            c.recv(1024)
            c.sendall(b"HTTP/1.1 101 Switching Protocols\r\n\r\n")
            f = c.makefile("rb")
            while True:
                head = f.read(2)
                if len(head) < 2 or head[0] & 15 == 8:
                    break
                mask, body = f.read(4), f.read(head[1] & 127)
                texts.append(bytes(b ^ mask[i % 4] for i, b in enumerate(body)).decode())
            closed.set()
        threading.Thread(target=serve, daemon=True).start()
        rx = udp()
        threading.Thread(target=relay.stream, args=(rx, queue.Queue(), self.state),
                         daemon=True).start()
        for i in range(20):
            relay.out.sendto(relay.osc_message("/lanes", "127.0.0.1", "a=%d" % i),
                             rx.getsockname())
            time.sleep(0.02)
            relay.out.sendto(relay.osc_message("/use", "127.0.0.1"), rx.getsockname())
            time.sleep(0.02)
        self.assertFalse(closed.is_set())
        self.assertTrue(closed.wait(4))
        self.assertEqual(len(opened), 1)
        self.assertEqual(texts[-2:], ["a=19", "off"])
        server.close()

    def test_only_our_patternflow_is_heard(self):
        rx = udp()
        self.state["only"] = "10.0.0.7"
        threading.Thread(target=relay.forward, args=(rx, self.state), daemon=True).start()
        msg = relay.osc_message("/patternflow/hello", "x")
        relay.out.sendto(msg, rx.getsockname())
        time.sleep(0.1)
        self.state["only"] = "127.0.0.1"
        relay.out.sendto(relay.osc_message("/patternflow/hello", "y"), rx.getsockname())
        self.assertEqual(self.heard()[1], ["y"])


if __name__ == "__main__":
    unittest.main()

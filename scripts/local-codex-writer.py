import json
import signal
import subprocess
import sys
from http.server import BaseHTTPRequestHandler, HTTPServer

workspace = sys.argv[1]


def stop(_signal, _frame):
    raise SystemExit(0)


signal.signal(signal.SIGTERM, stop)
with subprocess.Popen(
    ["codex", "app-server", "--listen", "stdio://"],
    stdin=subprocess.PIPE,
    stdout=subprocess.PIPE,
    text=True,
) as codex:
    def send(method, params, request_id=None):
        frame = {"method": method, "params": params}
        if request_id is not None:
            frame["id"] = request_id
        codex.stdin.write(json.dumps(frame) + "\n")
        codex.stdin.flush()

    def wait_for(predicate):
        for line in codex.stdout:
            message = json.loads(line)
            if predicate(message):
                return message
        raise RuntimeError("The fixture app-server closed unexpectedly")

    def request(request_id, method, params):
        send(method, params, request_id)
        return wait_for(lambda message: message.get("id") == request_id)["result"]

    def start(request_id, session, prompt):
        inputs = [{"type": "text", "text": prompt, "text_elements": []}]
        return request(request_id, "turn/start", {"threadId": session, "input": inputs})["turn"]["id"]

    def finish(turn):
        wait_for(
            lambda message: message.get("method") == "turn/completed" and message["params"]["turn"]["id"] == turn
        )

    try:
        request(1, "initialize", {"clientInfo": {"name": "dexy_writer_fixture", "version": "1"}})
        send("initialized", {})
        session = request(2, "thread/start", {"cwd": workspace})["thread"]["id"]
        finish(start(3, session, "Dexy session with another writer"))

        class WriterControl(BaseHTTPRequestHandler):
            def do_POST(self):
                if self.path != "/append":
                    self.send_error(404)
                    return
                turn = start(4, session, "Dexy writer added a message while open.")
                self.send_response(204)
                self.end_headers()
                self.wfile.flush()
                finish(turn)

        with HTTPServer(("127.0.0.1", 0), WriterControl) as server:
            print(session, f"http://127.0.0.1:{server.server_port}/append", flush=True)
            server.serve_forever()
    finally:
        codex.terminate()

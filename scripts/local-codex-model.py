import json
import sys
import time
import uuid
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path


class FixtureModel(BaseHTTPRequestHandler):
    def do_POST(self):
        if self.path.split("?")[0] != "/v1/responses":
            self.send_error(404)
            return

        payload = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
        latest_user = next(
            (item for item in reversed(payload.get("input", [])) if item.get("role") == "user"),
            {},
        )
        slow_turn = "Dexy integration wait" in json.dumps(latest_user)
        text = "Dexy fixture response from local Codex."
        item = {
            "id": f"msg_{uuid.uuid4().hex}",
            "type": "message",
            "role": "assistant",
            "phase": "final_answer",
            "content": [],
        }
        self.send_response(200)
        self.send_header("Content-Type", "text/event-stream")
        self.end_headers()
        try:
            self.event(type="response.output_item.added", item=item)
            self.event(type="response.output_text.delta", delta=text)
            if slow_turn:
                time.sleep(10)
            item["content"] = [{"type": "output_text", "text": text}]
            self.event(type="response.output_item.done", item=item)
            self.event(type="response.completed", response={"id": f"resp_{uuid.uuid4().hex}", "end_turn": True})
        except (BrokenPipeError, ConnectionResetError):
            return

    def event(self, **event):
        self.wfile.write(f"data: {json.dumps(event)}\n\n".encode())
        self.wfile.flush()


config, workspace = sys.argv[1:]
with ThreadingHTTPServer(("127.0.0.1", 0), FixtureModel) as server:
    Path(config).write_text(
        f"""
model = "gpt-5.4"
model_provider = "dexy_fixture"
approval_policy = "never"
sandbox_mode = "read-only"

[features]
plugins = false

[model_providers.dexy_fixture]
name = "Dexy test model"
base_url = "http://127.0.0.1:{server.server_port}/v1"
wire_api = "responses"
supports_websockets = false
requires_openai_auth = false
request_max_retries = 0
stream_max_retries = 0

[projects.{json.dumps(workspace, ensure_ascii=False)}]
trust_level = "trusted"
""".lstrip(),
        encoding="utf-8",
    )
    print("ready", flush=True)
    server.serve_forever()

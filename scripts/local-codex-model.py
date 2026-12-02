import json
import random
import shutil
import struct
import sys
import time
import uuid
import zlib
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
        prompt = json.dumps(latest_user)
        text = "Dexy fixture response from local Codex."
        if any(part.get("type") == "input_image" for part in latest_user.get("content", [])):
            text = "Dexy fixture received an image."
        if "Show the preview fixture." in prompt:
            text = "Here is the [fixture report](preview.txt)."
        item = {
            "id": f"msg_{uuid.uuid4().hex}",
            "type": "message",
            "role": "assistant",
            "phase": "final_answer",
            "content": [],
        }
        tool_output = any(
            entry.get("type") in {"function_call_output", "custom_tool_call_output"}
            for entry in payload.get("input", [])
        )
        if not tool_output:
            tool = self.fixture_tool(prompt)
            if tool is not None:
                name, arguments = tool
                item = {
                    "id": f"fc_{uuid.uuid4().hex}", "type": "function_call",
                    "call_id": f"call_{uuid.uuid4().hex}", "name": name,
                    "arguments": json.dumps(arguments),
                }
        self.send_response(200)
        self.send_header("Content-Type", "text/event-stream")
        self.end_headers()
        try:
            self.event(type="response.output_item.added", item=item)
            if item["type"] == "message":
                self.event(type="response.output_text.delta", delta=text)
                if slow_turn:
                    time.sleep(10)
                item["content"] = [{"type": "output_text", "text": text}]
            self.event(type="response.output_item.done", item=item)
            self.event(type="response.completed", response={
                "id": f"resp_{uuid.uuid4().hex}", "end_turn": True,
                "usage": {
                    "input_tokens": 1200, "input_tokens_details": {"cached_tokens": 0},
                    "output_tokens": 30, "output_tokens_details": {"reasoning_tokens": 5},
                    "total_tokens": 1230,
                },
            })
        except (BrokenPipeError, ConnectionResetError):
            return

    @staticmethod
    def fixture_tool(prompt):
        if "Dexy approval fixture" in prompt:
            return "exec_command", {
                "cmd": "printf dexy-command-fixture",
                "sandbox_permissions": "require_escalated",
                "justification": "Run the Dexy test fixture command.",
            }
        if "Dexy input fixture" in prompt:
            return "request_user_input", {"questions": [{
                "id": "variant", "header": "Variant", "question": "Which fixture variant?",
                "isSecret": False, "isOther": False, "options": [
                    {"label": "First", "description": "Use the first fixture."},
                    {"label": "Second", "description": "Use the second fixture."},
                ],
            }]}
        return None

    def event(self, **event):
        self.wfile.write(f"data: {json.dumps(event)}\n\n".encode())
        self.wfile.flush()


def large_fixture_image():
    width = height = 768
    pixels = random.Random(0).randbytes(width * height * 3)
    rows = b"".join(b"\0" + pixels[i:i + width * 3] for i in range(0, len(pixels), width * 3))

    def chunk(kind, content):
        return struct.pack(">I", len(content)) + kind + content + struct.pack(">I", zlib.crc32(kind + content))

    header = struct.pack(">IIBBBBB", width, height, 8, 2, 0, 0, 0)
    return b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", header) + chunk(b"IDAT", zlib.compress(rows)) + chunk(b"IEND", b"")


config, workspace = sys.argv[1:]
fixture_directory = Path(__file__).with_name("fixtures")
for filename in ("preview.png", "preview.pdf"):
    shutil.copyfile(fixture_directory / filename, Path(workspace) / filename)
(Path(workspace) / "preview.txt").write_text("Dexy fetched this text from the server.\n", encoding="utf-8")
(Path(workspace) / "history.png").write_bytes(large_fixture_image())
with (Path(workspace) / "large.txt").open("wb") as file:
    file.truncate(13 * 1024 * 1024)

with ThreadingHTTPServer(("127.0.0.1", 0), FixtureModel) as server:
    Path(config).write_text(
        f"""
model = "gpt-5.4"
model_provider = "dexy_fixture"
model_reasoning_effort = "high"
model_context_window = 100000
approval_policy = "on-request"
sandbox_mode = "read-only"

[features]
plugins = false
default_mode_request_user_input = true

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

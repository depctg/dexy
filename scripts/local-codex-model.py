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
        prompt = json.dumps(latest_user)
        delay = 20 if "Dexy composer hold" in prompt else 10 if "Dexy integration wait" in prompt else 0
        if "Dexy background fixture" in prompt:
            delay = 9
        text = "Dexy fixture response from local Codex."
        if "Dexy background fixture" in prompt:
            text = "Dexy background turn finished."
        images = sum(part.get("type") == "input_image" for part in latest_user.get("content", []))
        if images:
            text = "Dexy fixture received an image." if images == 1 else f"Dexy fixture received {images} images."
        if "attachment-fixture.bin" in prompt:
            uploads = Path(config).parent / "roxy-uploads"
            if any(str(file) in prompt and file.read_bytes() == b"\x00\xff\x80X"
                   for file in uploads.glob("*attachment-fixture.bin")):
                text += " The attached binary matches."
        if "Show the preview fixture." in prompt:
            text = (
                "Here are the [fixture report](preview.txt), [fixture image](preview.png), "
                "and [fixture PDF](preview.pdf)."
            )
        if "Dexy rich text fixture" in prompt:
            text = (
                r"Inline \(x^2\) and [reference](https://example.com/)."
                "\n\n$$\na^2 + b^2 = c^2\n$$\n\n"
                "| Item | Value |\n| --- | --- |\n| Total | 42 |\n\n"
                "```python\nprint(42)\n```"
            )
        if "Dexy selection fixture" in prompt:
            effort = (payload.get("reasoning") or {}).get("effort")
            text = f"Selected {payload.get('model')} at {effort}."
        if "Dexy composer hold for stop" in prompt:
            text = "**Interrupted reply** with details."
        live_reasoning = "Dexy live reasoning fixture" in prompt
        other_writer = "Dexy writer added a message while open." in prompt
        if live_reasoning:
            text = "**The reasoning fixture** is complete."
        if other_writer:
            text = "The other Codex client finished the new turn."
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
            if live_reasoning:
                self.stream_reasoning()
            inline_question = "Roxy inline question fixture" in prompt and not tool_output
            if other_writer or inline_question:
                commentary = {
                    "type": "message", "role": "assistant", "id": f"msg_{uuid.uuid4().hex}",
                    "phase": "commentary", "content": [],
                }
                self.event(type="response.output_item.added", item=commentary)
                line = "The other Codex client is still working."
                if inline_question:
                    line = ("" if "without context" in prompt else "Ready. ") + "**Which format?**"
                self.event(type="response.output_text.delta", delta=line)
                commentary["content"] = [{"type": "output_text", "text": line}]
                self.event(type="response.output_item.done", item=commentary)
                if other_writer:
                    time.sleep(10)
            self.event(type="response.output_item.added", item=item)
            if item["type"] == "message":
                if "Roxy burst fixture" in prompt:
                    # Hold back the full item so the browser has to observe
                    # the ordered text from the burst of individual updates.
                    parts = [f"{i:04d}" for i in range(4096)]
                    for part in parts:
                        self.event(type="response.output_text.delta", delta=part)
                    time.sleep(2)
                    self.event(type="response.output_text.delta", delta=" done")
                    text = "".join(parts) + " done"
                elif live_reasoning:
                    first, rest = text.split(" is complete.")
                    self.event(type="response.output_text.delta", delta=first)
                    time.sleep(4)
                    self.event(type="response.output_text.delta", delta=" is complete." + rest)
                else:
                    self.event(type="response.output_text.delta", delta=text)
                if delay:
                    time.sleep(delay)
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

    def stream_reasoning(self):
        item = {"id": f"rs_{uuid.uuid4().hex}", "type": "reasoning", "summary": []}
        self.event(type="response.output_item.added", item=item)
        self.event(type="response.reasoning_summary_part.added", item_id=item["id"], summary_index=0,
                   part={"type": "summary_text", "text": ""})
        first, rest = "Inspecting the fixture", " and checking the result."
        self.event(type="response.reasoning_summary_text.delta", item_id=item["id"], summary_index=0, delta=first)
        time.sleep(2)
        self.event(type="response.reasoning_summary_text.delta", item_id=item["id"], summary_index=0, delta=rest)
        item["summary"] = [{"type": "summary_text", "text": first + rest}]
        self.event(type="response.output_item.done", item=item)
        time.sleep(4)

    @staticmethod
    def fixture_tool(prompt):
        if "Dexy approval fixture" in prompt:
            return "exec_command", {
                "cmd": "printf dexy-command-fixture",
                "sandbox_permissions": "require_escalated",
                "justification": "Run the Dexy test fixture command.",
            }
        if "Roxy inline question fixture" in prompt:
            return "request_user_input", {"questions": [{
                "id": "format", "header": "Format", "question": "Which format?",
                "options": [
                    {"label": "CSV", "description": "A spreadsheet."},
                    {"label": "JSON", "description": "Structured data."},
                ],
            }]}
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
catalog = Path(config).with_name("fixture-models.json")
catalog.write_text(json.dumps({"models": [
    {
        "slug": slug, "display_name": name, "default_reasoning_level": "high",
        "supported_reasoning_levels": [
            {"effort": "medium", "description": "Medium effort"},
            {"effort": "high", "description": "High effort"},
        ],
        "shell_type": "unified_exec", "visibility": "list", "supported_in_api": True,
        "priority": priority, "base_instructions": "Answer the fixture prompt.", "support_verbosity": False,
        "truncation_policy": {"mode": "tokens", "limit": 10000}, "experimental_supported_tools": [],
        "context_window": 100000, "input_modalities": ["text", "image"],
    }
    for priority, (slug, name) in enumerate([
        ("dexy-fixture-primary", "Fixture Primary"), ("dexy-fixture-alternate", "Fixture Alternate"),
    ])
]}), encoding="utf-8")
fixture_directory = Path(__file__).with_name("fixtures")
for filename in ("preview.png", "preview.pdf"):
    shutil.copyfile(fixture_directory / filename, Path(workspace) / filename)
(Path(workspace) / "alternate").mkdir(exist_ok=True)
(Path(workspace) / "preview.txt").write_text("Dexy fetched this text from the server.\n", encoding="utf-8")
(Path(workspace) / "history.png").write_bytes(large_fixture_image())
with (Path(workspace) / "large.txt").open("wb") as file:
    file.truncate(13 * 1024 * 1024)

with ThreadingHTTPServer(("127.0.0.1", 0), FixtureModel) as server:
    Path(config).write_text(
        f"""
model = "dexy-fixture-primary"
model_provider = "dexy_fixture"
model_catalog_json = {json.dumps(str(catalog))}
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

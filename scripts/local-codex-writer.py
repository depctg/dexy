import json
import signal
import subprocess
import sys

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

    try:
        request(1, "initialize", {"clientInfo": {"name": "dexy_writer_fixture", "version": "1"}})
        send("initialized", {})
        session = request(2, "thread/start", {"cwd": workspace})["thread"]["id"]
        prompt = "Dexy session with another writer"
        inputs = [{"type": "text", "text": prompt, "text_elements": []}]
        turn = request(3, "turn/start", {"threadId": session, "input": inputs})["turn"]["id"]
        wait_for(
            lambda message: message.get("method") == "turn/completed" and message["params"]["turn"]["id"] == turn
        )
        print(session, flush=True)
        codex.wait()
    finally:
        codex.terminate()

#!/usr/bin/env python3
"""Control Turbo AI Lab on a HarmonyOS device through HDC."""
import argparse
import base64
import contextlib
import getpass
import json
import mimetypes
import os
from pathlib import Path
import re
import socket
import subprocess
import sys
import urllib.error
import urllib.request
import uuid

CONTROL_PORT = 17647
BUNDLE = "com.torry.turbochat"
IMPORT_ROOT = "/data/storage/el2/base/haps/entry/files/model-imports/"
MODEL_TYPES = ("chat", "decision", "embedding", "rerank")


class NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, request, file, code, message, headers, redirect_url):
        return None


OPENER = urllib.request.build_opener(urllib.request.ProxyHandler({}), NoRedirect())


class CommandError(Exception):
    def __init__(self, code, message):
        super().__init__(message)
        self.code = code


def hdc(*args, cwd=None, timeout=20):
    env = os.environ.copy()
    env.pop("TURBO_CONTROL_KEY", None)
    env.pop("TURBO_API_KEY", None)
    try:
        result = subprocess.run(
            [os.environ.get("TURBO_HDC", "hdc"), *args],
            cwd=cwd, env=env, timeout=timeout, capture_output=True, text=True, encoding="utf-8", errors="replace",
        )
    except FileNotFoundError as error:
        raise CommandError("hdc_missing", "HDC is not on PATH. Set TURBO_HDC to its executable.") from error
    except subprocess.TimeoutExpired as error:
        raise CommandError("hdc_timeout", "HDC did not respond before the timeout.") from error
    output = result.stdout.strip()
    if result.returncode or "[Fail]" in output:
        raise CommandError("hdc_failed", result.stderr.strip() or output or "HDC failed.")
    return output


@contextlib.contextmanager
def forward(device, remote_port):
    with socket.socket() as local:
        local.bind(("127.0.0.1", 0))
        local_port = local.getsockname()[1]
    source, destination = f"tcp:{local_port}", f"tcp:{remote_port}"
    result = hdc("-t", device, "fport", source, destination)
    if "result:ok" not in result.replace(" ", "").lower():
        raise CommandError("forward_failed", result or "HDC did not confirm the port forward.")
    try:
        yield f"http://127.0.0.1:{local_port}"
    finally:
        try:
            hdc("-t", device, "fport", "rm", source, destination)
        except CommandError as error:
            print(f"Could not remove HDC forward {source} {destination}: {error}", file=sys.stderr)


def request(base, path, token, payload, timeout):
    body = json.dumps(payload, ensure_ascii=False).encode("utf-8")
    headers = {"Content-Type": "application/json"}
    if token:
        headers["Authorization"] = f"Bearer {token}"
    req = urllib.request.Request(base + path, data=body, headers=headers, method="POST")
    try:
        with OPENER.open(req, timeout=timeout) as response:
            return json.load(response)
    except urllib.error.HTTPError as error:
        try:
            details = json.load(error)["error"]
            raise CommandError(details.get("code") or "http_error", details.get("message") or str(error)) from error
        except (ValueError, KeyError, TypeError):
            raise CommandError("http_error", f"HTTP {error.code}") from error
    except (urllib.error.URLError, OSError) as error:
        raise CommandError("unreachable", "Could not reach Turbo. Check that the app and the requested service are running.") from error


def credential(name, prompt, required=True):
    secret = os.environ.get(name, "").strip()
    if not secret and required and sys.stdin.isatty():
        secret = getpass.getpass(prompt).strip()
    if required and not secret:
        raise CommandError("credential_missing", f"Set {name} in the local environment.")
    return secret


class Device:
    def __init__(self, target, control, timeout, url):
        self.target = target
        self.control = control
        self.timeout = timeout
        self.url = url

    def command(self, action, **fields):
        return request(self.url, "/turbo/control", self.control, {"action": action, **fields}, self.timeout)

    def inference(self, path, payload):
        state = self.command("api.status")
        if not state["running"]:
            raise CommandError("api_stopped", "Start the inference service with turbo api start --local.")
        key = credential("TURBO_API_KEY", "Inference API key: ", state["requiresKey"])
        with forward(self.target, state["port"]) as endpoint:
            return request(endpoint, path, key, payload, self.timeout)


def add_output(parser):
    parser.add_argument("--json", action="store_true", default=argparse.SUPPRESS,
                        help="Emit a JSON result, including for errors.")


def subcommand(parent, name, help_text, handler):
    parser = parent.add_parser(name, help=help_text, description=help_text)
    add_output(parser)
    parser.set_defaults(handler=handler)
    return parser


def model_fields(args):
    return {name: getattr(args, name) for name in ("type", "model", "threads")
            if getattr(args, name, None) is not None}


def require_import_support(device, model_type):
    if model_type == "chat":
        return
    if f"model_import_{model_type}" not in device.command("status").get("features", []):
        raise CommandError("unsupported_import", f"The installed app does not support {model_type} imports.")


def model_scan(args, device):
    require_import_support(device, args.type)
    return device.command("model.scan", type=args.type)


def model_import(args, device):
    if args.directory.expanduser().is_symlink():
        raise CommandError("invalid_directory", "Select the model folder itself.")
    directory = args.directory.expanduser().resolve()
    name = directory.name
    if name == "tmp" or not directory.is_dir() or not re.fullmatch(r"[A-Za-z0-9][A-Za-z0-9._-]{0,119}", name) or ".." in name:
        raise CommandError("invalid_directory", "Choose a model folder with a safe directory name.")
    require_import_support(device, args.type)
    entries = list(directory.rglob("*"))
    if any(entry.is_symlink() for entry in entries):
        raise CommandError("invalid_directory", "Use a model directory without symbolic links.")
    files = [entry for entry in entries if entry.is_file()]
    if not files:
        raise CommandError("invalid_directory", "The model directory is empty.")
    total_bytes = sum(entry.stat().st_size for entry in files)
    transfer = uuid.uuid4().hex
    fields = {"directory": name, "type": args.type, "transfer": transfer}
    prepared = device.command("model.prepare", **fields)
    destination = prepared.get("directory")
    root = {"chat": "model-imports", "embedding": "embedding-models",
            "decision": "decision-models", "rerank": "rerank-models"}[args.type]
    staged = bool(destination and destination.endswith(f"/{root}/tmp/{transfer}"))
    if not staged:
        if args.type != "chat" or destination:
            raise CommandError("unsupported_import", "Update Turbo on the device to import this model type.")
        destination = IMPORT_ROOT
        fields.pop("transfer")
    try:
        output = hdc("-t", device.target, "file", "send", "-b", BUNDLE, name, destination.rstrip("/") + "/",
                     cwd=directory.parent, timeout=3600)
        if "FileTransfer finish" not in output:
            raise CommandError("transfer_failed", "HDC did not confirm the model file transfer.")
        result = device.command("model.scan", fileCount=len(files), totalBytes=total_bytes, **fields)
    finally:
        if staged:
            try:
                device.command("model.discard", **fields)
            except CommandError as error:
                print(f"Could not clean the temporary transfer directory: {error}", file=sys.stderr)
    if not result.get("models"):
        errors = result.get("errors", [])
        raise CommandError("import_rejected", errors[0] if errors else "The app could not register the copied model.")
    return result


def image_data(path):
    kind = mimetypes.guess_type(path.name)[0]
    if kind not in ("image/png", "image/jpeg", "image/webp"):
        raise CommandError("invalid_image", "Use a PNG, JPEG or WebP file.")
    return f"data:{kind};base64," + base64.b64encode(path.read_bytes()).decode("ascii")


def chat(args, device):
    content = args.prompt
    if args.image:
        content = [{"type": "text", "text": args.prompt},
                   {"type": "image_url", "image_url": {"url": image_data(args.image)}}]
    payload = {"messages": [{"role": "user", "content": content}]}
    if args.model:
        payload["model"] = args.model
    if args.max_tokens is not None:
        payload["max_tokens"] = args.max_tokens
    return device.inference("/v1/chat/completions", payload)


def decide(args, device):
    with args.request.open(encoding="utf-8-sig") as source:
        payload = json.load(source)
    if not isinstance(payload, dict):
        raise CommandError("invalid_request", "The decision request must be a JSON object.")
    return device.inference("/v1/decisions", payload)


def embed(args, device):
    return device.inference("/v1/embeddings", {"input": args.text})


def rerank(args, device):
    return device.inference("/v1/rerank", {"query": args.query, "documents": args.document})


def parser():
    root = argparse.ArgumentParser(prog="turbo", description="Control Turbo AI Lab on a connected HarmonyOS device.")
    root.add_argument("--device", default=os.environ.get("TURBO_DEVICE"), help="HDC device ID, or set TURBO_DEVICE.")
    root.add_argument("--timeout", type=float, default=240, help="Request timeout in seconds (default: 240).")
    add_output(root)
    commands = root.add_subparsers(dest="group", required=True)
    subcommand(commands, "status", "Show the app version, device capabilities, API and loaded models.",
               lambda args, device: device.command("status"))
    models = commands.add_parser("model", help="Find, import, load and release models.").add_subparsers(required=True)
    listing = subcommand(models, "list", "List registered models and their installation and load status.",
                         lambda args, device: device.command("model.list", **model_fields(args)))
    listing.add_argument("--type", choices=MODEL_TYPES, help="Only show models of this type.")
    scan = subcommand(models, "scan", "Register compatible models already pushed to the device.",
                     model_scan)
    scan.add_argument("--type", choices=MODEL_TYPES, default="chat", help="Scan this category on the device (default: chat).")
    import_command = subcommand(models, "import", "Push and register a local MNN model directory.", model_import)
    import_command.add_argument("directory", type=Path)
    import_command.add_argument("--type", choices=MODEL_TYPES, default="chat",
                                help="Validate for this runtime (default: chat). Decision: Laya FP16 or H2O-Lightning v1.4.2 decision packages; "
                                     "embedding: recognized MNN text encoders; rerank: recognized official MNN Qwen3-Reranker 0.6B/4B/8B packages.")
    for name in ("load", "reload", "unload"):
        help_text = {"load": "Load a registered model.", "reload": "Reload a model with its current or new settings.",
                     "unload": "Release the currently loaded model of this type."}[name]
        model_parser = subcommand(models, name, help_text,
                                  lambda args, device: device.command(f"model.{args.operation}", **model_fields(args)))
        model_parser.set_defaults(operation=name)
        model_parser.add_argument("--type", choices=MODEL_TYPES, default="chat")
        if name != "unload":
            model_parser.add_argument("model", nargs=None if name == "load" else "?",
                                      help="Model ID from model list. Reload defaults to the loaded model ID.")
            model_parser.add_argument("--threads", type=int)
            model_parser.add_argument("--wait", action="store_true", help="Wait for the result (the default).")
    apis = commands.add_parser("api", help="Start or stop the inference service or check its state.").add_subparsers(required=True)
    subcommand(apis, "status", "Show inference service state.",
               lambda args, device: device.command("api.status"))
    start = subcommand(apis, "start", "Start the inference service on the device loopback address.",
                       lambda args, device: device.command("api.start"))
    start.add_argument("--local", action="store_true", help="Listen on device loopback only (the default).")
    subcommand(apis, "stop", "Stop the inference service.",
               lambda args, device: device.command("api.stop"))
    chatting = subcommand(commands, "chat", "Send a chat prompt and optionally a local image.", chat)
    chatting.add_argument("prompt")
    chatting.add_argument("--image", type=Path)
    chatting.add_argument("--model")
    chatting.add_argument("--max-tokens", type=int)
    decision = subcommand(commands, "decide", "Send a decision API request from a JSON file.", decide)
    decision.add_argument("request", type=Path)
    embedding = subcommand(commands, "embed", "Embed one or more text inputs.", embed)
    embedding.add_argument("text", nargs="+")
    ranking = subcommand(commands, "rerank", "Rank one or more documents against a query.", rerank)
    ranking.add_argument("query")
    ranking.add_argument("document", nargs="+")
    return root


def main(argv=None):
    root = parser()
    args = root.parse_args(argv)
    json_output = getattr(args, "json", False)
    try:
        if not args.device:
            raise CommandError("device_required", "Use --device DEVICE_ID or set TURBO_DEVICE. Run hdc list targets for IDs.")
        if not 0 < args.timeout < float("inf"):
            raise CommandError("invalid_timeout", "The request timeout must be positive and finite.")
        token = credential("TURBO_CONTROL_KEY", "Control key: ")
        with forward(args.device, CONTROL_PORT) as endpoint:
            value = args.handler(args, Device(args.device, token, args.timeout, endpoint))
        if not json_output and args.group == "chat":
            print(value["choices"][0]["message"]["content"])
        else:
            print(json.dumps(value, ensure_ascii=False, indent=None if json_output else 2))
        return 0
    except (CommandError, OSError, ValueError) as error:
        code = error.code if isinstance(error, CommandError) else "local_input_error"
        if json_output:
            print(json.dumps({"error": {"code": code, "message": str(error)}}, ensure_ascii=False))
        else:
            print(f"{code}: {error}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.stdout.reconfigure(encoding="utf-8", errors="replace")
    sys.stderr.reconfigure(encoding="utf-8", errors="replace")
    sys.exit(main())

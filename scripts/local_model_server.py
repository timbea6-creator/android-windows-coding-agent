import argparse
import hmac
import json
import os
import sys
import traceback
from http.server import BaseHTTPRequestHandler, HTTPServer
from pathlib import Path


def load_model(model_path, adapter_path):
    import torch
    from peft import PeftModel
    from transformers import AutoModelForCausalLM, AutoTokenizer

    model_path = Path(model_path).expanduser().resolve()
    adapter_path = Path(adapter_path).expanduser().resolve()
    if not (model_path / "config.json").is_file():
        raise ValueError("The model folder must contain a Hugging Face config.json.")
    if not (adapter_path / "adapter_config.json").is_file():
        raise ValueError("The adapter folder must contain adapter_config.json.")

    tokenizer = AutoTokenizer.from_pretrained(
        str(model_path),
        local_files_only=True,
        trust_remote_code=False,
        use_fast=True,
    )
    device = "cuda" if torch.cuda.is_available() else "cpu"
    model = AutoModelForCausalLM.from_pretrained(
        str(model_path),
        local_files_only=True,
        trust_remote_code=False,
        use_safetensors=True,
        torch_dtype=torch.float16 if device == "cuda" else torch.float32,
    )
    model = PeftModel.from_pretrained(
        model,
        str(adapter_path),
        local_files_only=True,
        is_trainable=False,
    )
    model.to(device)
    model.eval()
    return model, tokenizer, device


def make_handler(model, tokenizer, device, token):
    import torch

    class Handler(BaseHTTPRequestHandler):
        def do_GET(self):
            if self.path != "/health":
                self.send_error(404)
                return
            self._send_json(200, {"ready": True})

        def do_POST(self):
            if self.path != "/v1/chat/completions":
                self.send_error(404)
                return
            authorization = self.headers.get("Authorization", "")
            if not hmac.compare_digest(authorization, f"Bearer {token}"):
                self.send_error(401)
                return
            try:
                length = int(self.headers.get("Content-Length", "0"))
                if length <= 0 or length > 6 * 1024 * 1024:
                    self.send_error(413)
                    return
                payload = json.loads(self.rfile.read(length))
                messages = payload.get("messages")
                if not isinstance(messages, list) or not messages:
                    raise ValueError("A non-empty messages array is required.")
                if tokenizer.chat_template:
                    prompt = tokenizer.apply_chat_template(
                        messages,
                        tokenize=False,
                        add_generation_prompt=True,
                    )
                else:
                    prompt = "\n\n".join(
                        f"{message.get('role', 'user').capitalize()}:\n"
                        f"{message.get('content', '')}"
                        for message in messages
                    ) + "\n\nAssistant:\n"
                inputs = tokenizer(
                    prompt,
                    return_tensors="pt",
                    truncation=True,
                    max_length=8192,
                ).to(device)
                with torch.inference_mode():
                    output = model.generate(
                        **inputs,
                        max_new_tokens=2048,
                        do_sample=False,
                        pad_token_id=tokenizer.pad_token_id or tokenizer.eos_token_id,
                    )
                content = tokenizer.decode(
                    output[0][inputs["input_ids"].shape[-1]:],
                    skip_special_tokens=True,
                )
                self._send_json(
                    200,
                    {
                        "choices": [
                            {
                                "message": {
                                    "role": "assistant",
                                    "content": content,
                                }
                            }
                        ]
                    },
                )
            except Exception as error:
                self._send_json(500, {"error": str(error)})

        def _send_json(self, status, value):
            body = json.dumps(value).encode("utf-8")
            self.send_response(status)
            self.send_header("Content-Type", "application/json; charset=utf-8")
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)

        def log_message(self, format_string, *args):
            print(format_string % args, file=sys.stderr, flush=True)

    return Handler


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--model", required=True)
    parser.add_argument("--adapter", required=True)
    parser.add_argument("--port", type=int, required=True)
    args = parser.parse_args()
    token = os.environ.get("LOCAL_AGENT_TOKEN")
    if not token:
        raise ValueError("LOCAL_AGENT_TOKEN is required.")

    model, tokenizer, device = load_model(args.model, args.adapter)
    server = HTTPServer(
        ("127.0.0.1", args.port),
        make_handler(model, tokenizer, device, token),
    )
    print(json.dumps({"ready": True, "device": device}), flush=True)
    server.serve_forever()


if __name__ == "__main__":
    try:
        main()
    except Exception:
        traceback.print_exc(file=sys.stderr)
        raise

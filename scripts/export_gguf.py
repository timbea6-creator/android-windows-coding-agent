import argparse
import subprocess
import sys
import tempfile
from pathlib import Path


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--model")
    parser.add_argument("--adapter")
    parser.add_argument("--full-model")
    parser.add_argument("--llama-cpp", required=True)
    parser.add_argument("--output", required=True)
    parser.add_argument("--trust-remote-code", action="store_true")
    args = parser.parse_args()

    if bool(args.adapter) == bool(args.full_model):
        raise ValueError("Choose either a LoRA adapter or a full-weight model.")
    if args.adapter and not args.model:
        raise ValueError("Choose the base model for the selected LoRA adapter.")
    model_path = Path(args.full_model or args.model).expanduser().resolve()
    adapter_path = (
        Path(args.adapter).expanduser().resolve() if args.adapter else None
    )
    llama_cpp_path = Path(args.llama_cpp).expanduser().resolve()
    output_path = Path(args.output).expanduser().resolve()
    converter = llama_cpp_path / "convert_hf_to_gguf.py"

    if not (model_path / "config.json").is_file():
        raise ValueError("The model folder must contain config.json.")
    if adapter_path and not (adapter_path / "adapter_config.json").is_file():
        raise ValueError("The adapter folder must contain adapter_config.json.")
    if not converter.is_file():
        raise ValueError("The llama.cpp folder must contain convert_hf_to_gguf.py.")
    if output_path.suffix.lower() != ".gguf":
        raise ValueError("Choose an output path ending in .gguf.")

    import torch
    from transformers import AutoModelForCausalLM, AutoTokenizer

    if args.trust_remote_code:
        print(
            "WARNING: executing custom Python model code from the selected local model folder.",
            flush=True,
        )
    tokenizer = AutoTokenizer.from_pretrained(
        str(model_path),
        local_files_only=True,
        trust_remote_code=args.trust_remote_code,
        use_fast=True,
    )
    model = AutoModelForCausalLM.from_pretrained(
        str(model_path),
        local_files_only=True,
        trust_remote_code=args.trust_remote_code,
        use_safetensors=True,
        torch_dtype=torch.float16,
    )
    if adapter_path:
        from peft import PeftModel

        model = PeftModel.from_pretrained(
            model,
            str(adapter_path),
            local_files_only=True,
            is_trainable=False,
        )
        model = model.merge_and_unload(safe_merge=True)

    output_path.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(prefix="coding-agent-merged-") as directory:
        merged_path = Path(directory)
        model.save_pretrained(
            merged_path,
            safe_serialization=True,
            max_shard_size="2GB",
        )
        tokenizer.save_pretrained(merged_path)
        subprocess.run(
            [
                sys.executable,
                str(converter),
                str(merged_path),
                "--outfile",
                str(output_path),
                "--outtype",
                "f16",
            ],
            cwd=llama_cpp_path,
            check=True,
        )
    print(f"GGUF model saved to {output_path}", flush=True)


if __name__ == "__main__":
    main()

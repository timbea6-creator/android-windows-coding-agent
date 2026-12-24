import argparse
import json
from pathlib import Path


def read_examples(path):
    examples = []
    with open(path, encoding="utf-8") as dataset:
        for line_number, line in enumerate(dataset, start=1):
            if not line.strip():
                continue
            example = json.loads(line)
            messages = example.get("messages")
            if not isinstance(messages, list) or len(messages) < 2:
                raise ValueError(f"Dataset line {line_number} needs user and assistant messages.")
            if not all(
                isinstance(message, dict)
                and message.get("role") in {"system", "user", "assistant"}
                and isinstance(message.get("content"), str)
                for message in messages
            ):
                raise ValueError(f"Dataset line {line_number} has invalid messages.")
            examples.append(messages)
    if not examples:
        raise ValueError("The selected dataset contains no valid training examples.")
    return examples


def validate_output_path(model_path, output_path):
    model_path = Path(model_path).expanduser().resolve()
    output_path = Path(output_path).expanduser().resolve()
    if (
        model_path == output_path
        or model_path in output_path.parents
        or output_path in model_path.parents
    ):
        raise ValueError("The training output must be separate from the base model folder.")
    if output_path.exists():
        raise ValueError("The training output folder already exists; choose a new folder.")
    return model_path, output_path


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--model", required=True)
    parser.add_argument("--dataset", required=True)
    parser.add_argument("--output", required=True)
    parser.add_argument("--epochs", type=float, default=1.0)
    parser.add_argument("--mode", choices=("lora", "full"), default="lora")
    parser.add_argument("--trust-remote-code", action="store_true")
    args = parser.parse_args()

    model_path, output_path = validate_output_path(args.model, args.output)
    if not (model_path / "config.json").is_file():
        raise ValueError("The model folder must contain a Hugging Face config.json.")
    if args.trust_remote_code:
        print(
            "WARNING: executing custom Python model code from the selected local model folder.",
            flush=True,
        )

    import torch
    from datasets import Dataset
    from peft import LoraConfig, TaskType, get_peft_model
    from transformers import (
        AutoModelForCausalLM,
        AutoTokenizer,
        DataCollatorForLanguageModeling,
        Trainer,
        TrainingArguments,
    )

    examples = read_examples(args.dataset)
    tokenizer = AutoTokenizer.from_pretrained(
        str(model_path),
        local_files_only=True,
        trust_remote_code=args.trust_remote_code,
        use_fast=True,
    )
    if tokenizer.pad_token is None:
        tokenizer.pad_token = tokenizer.eos_token

    device = "cuda" if torch.cuda.is_available() else "cpu"
    model = AutoModelForCausalLM.from_pretrained(
        str(model_path),
        local_files_only=True,
        trust_remote_code=args.trust_remote_code,
        use_safetensors=True,
        torch_dtype=torch.float16 if device == "cuda" else torch.float32,
    )
    model.config.use_cache = False
    if args.mode == "lora":
        model = get_peft_model(
            model,
            LoraConfig(
                r=8,
                lora_alpha=16,
                lora_dropout=0.05,
                bias="none",
                task_type=TaskType.CAUSAL_LM,
                target_modules="all-linear",
            ),
        )
        model.print_trainable_parameters()
    else:
        for parameter in model.parameters():
            parameter.requires_grad_(True)
        print(
            "Full-weight mode updates all model parameters and can require substantial GPU memory.",
            flush=True,
        )

    def format_messages(messages):
        if tokenizer.chat_template:
            return tokenizer.apply_chat_template(
                messages,
                tokenize=False,
                add_generation_prompt=False,
            )
        return "\n\n".join(
            f"{message['role'].capitalize()}:\n{message['content']}"
            for message in messages
        )

    dataset = Dataset.from_list(
        [{"text": format_messages(messages)} for messages in examples]
    )

    def tokenize(batch):
        return tokenizer(batch["text"], truncation=True, max_length=2048)

    tokenized = dataset.map(tokenize, batched=True, remove_columns=["text"])
    output_path.mkdir(parents=True, exist_ok=False)
    training_args = TrainingArguments(
        output_dir=str(output_path),
        num_train_epochs=args.epochs,
        per_device_train_batch_size=1,
        gradient_accumulation_steps=4,
        learning_rate=2e-4 if args.mode == "lora" else 2e-5,
        logging_steps=1,
        save_strategy="epoch",
        save_total_limit=2,
        report_to="none",
        fp16=device == "cuda",
        gradient_checkpointing=True,
        use_cpu=device == "cpu",
        dataloader_pin_memory=device == "cuda",
    )
    trainer = Trainer(
        model=model,
        args=training_args,
        train_dataset=tokenized,
        data_collator=DataCollatorForLanguageModeling(
            tokenizer=tokenizer,
            mlm=False,
        ),
        processing_class=tokenizer,
    )
    trainer.train()
    model.save_pretrained(
        str(output_path),
        safe_serialization=True,
        max_shard_size="2GB",
    )
    tokenizer.save_pretrained(str(output_path))
    artifact = "LoRA adapter" if args.mode == "lora" else "full model weights"
    print(f"{artifact} saved to {output_path}", flush=True)


if __name__ == "__main__":
    main()

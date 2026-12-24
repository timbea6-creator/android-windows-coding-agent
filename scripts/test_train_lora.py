import json
import tempfile
import unittest
from pathlib import Path

from train_lora import read_examples, validate_output_path


class TrainingInputTests(unittest.TestCase):
    def test_reads_chat_examples(self):
        with tempfile.TemporaryDirectory() as temporary:
            dataset = Path(temporary) / "examples.jsonl"
            dataset.write_text(
                json.dumps(
                    {
                        "messages": [
                            {"role": "user", "content": "Write a function."},
                            {"role": "assistant", "content": "def answer(): pass"},
                        ]
                    }
                )
                + "\n",
                encoding="utf-8",
            )

            self.assertEqual(len(read_examples(dataset)), 1)

    def test_rejects_output_inside_base_model_folder(self):
        with tempfile.TemporaryDirectory() as temporary:
            model = Path(temporary) / "model"
            output = model / "trained-copy"

            with self.assertRaisesRegex(ValueError, "separate"):
                validate_output_path(model, output)

    def test_rejects_output_that_contains_base_model_folder(self):
        with tempfile.TemporaryDirectory() as temporary:
            output = Path(temporary) / "models"
            model = output / "base"

            with self.assertRaisesRegex(ValueError, "separate"):
                validate_output_path(model, output)

    def test_rejects_existing_output_folder(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            model = root / "base"
            output = root / "trained"
            output.mkdir()

            with self.assertRaisesRegex(ValueError, "already exists"):
                validate_output_path(model, output)


if __name__ == "__main__":
    unittest.main()

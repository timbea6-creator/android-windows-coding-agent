# Android and Windows Coding Agent

A Flutter coding-agent client for local workspaces on Windows and selected source
files on Android. It supports OpenAI GPT and DeepSeek through their
OpenAI-compatible APIs, and Anthropic Claude through the Messages API.

## Install

[![Install Android](https://img.shields.io/badge/Install-Android_APK-3DDC84?logo=android&logoColor=white)](https://github.com/timbea6-creator/android-windows-coding-agent/releases/latest/download/Local-Coding-Agent-Android.apk)
[![Install Windows](https://img.shields.io/badge/Install-Windows-0078D4?logo=windows&logoColor=white)](https://github.com/timbea6-creator/android-windows-coding-agent/releases/latest/download/Local-Coding-Agent-Windows-Setup.exe)

These buttons download the latest Android APK or Windows setup installer.
They will work after the first tagged release is published.

## What it does

- On Windows, opens a workspace folder, loads up to 50 supported text files
  (64 KiB each), proposes complete-file edits, and writes them only after you
  approve the preview.
- On Android, imports up to 50 text files from the system document picker.
  Approved edits stay in the app until you export each changed file with the
  Android save dialog. Android shell/build execution is intentionally not part
  of this first version.
- Sends the selected workspace files and your prompt to the configured model
  endpoint. Do not select files you do not want to share with that provider.
- Stores the endpoint, model name, and API key using platform secure storage.
- Selects OpenAI, Anthropic, DeepSeek, or a custom OpenAI-compatible provider in
  **Model settings**. Enter the model ID and API key for the selected provider.
- On Windows, runs a manually entered PowerShell command in the workspace only
  after a confirmation dialog. Commands run with your Windows account.

The agent never runs model-generated commands. Review each proposed file change
before applying it.

To let the agent edit its own source, open the repository containing this app
as the workspace (or select its source files on Android) and describe the
requested change. It previews complete proposed files and writes/exports them
only after your approval. The running app does not rebuild or replace itself;
build and install the approved source changes separately.

## Memory, research, and local fine-tuning

- Coding prompts and responses, approved edits, and research summaries are saved
  in the app's local support folder. Saved coding memory is only sent to a model
  when the memory setting is enabled; saved data is not encrypted by the app.
- Research accepts up to three URLs per request. It reads those URLs only,
  extracts page text or available YouTube captions, and sends the source text
  with your question to the selected model endpoint. A transcript can be pasted
  when a video has no available captions.
- On Windows, select approved coding examples and a local Hugging Face model to
  train a LoRA adapter. Training and inference run locally; a GPU is recommended.
  Android can review examples and export a JSONL dataset, but cannot train or run
  the local model.

To enable Windows training and local inference, install Python and the optional
dependencies from a PowerShell terminal:

```powershell
python -m pip install -r scripts/training-requirements.txt
```

The base model must already be downloaded to the device. Training loads it with
network access disabled; training examples and model files are not uploaded.

### Use the model in other tools

- **GGUF for Ollama or LM Studio:** install/clone `llama.cpp` and its Python
  conversion requirements, then choose the base model, LoRA adapter, and
  `llama.cpp` folder on the Train page. **Export portable GGUF** merges the
  adapter and writes an FP16 `.gguf` file locally. Import that file into a
  compatible tool. Conversion supports the model architectures supported by
  the selected `llama.cpp` version and can require substantial disk space and
  memory.
- **Another agent on the same computer:** start local inference, choose
  **Connect another agent**, and copy the OpenAI-compatible base URL, model ID,
  and API key into that agent's provider settings. The local server binds to
  loopback only; other devices cannot connect to it.

## Build

Install Flutter 3.47 or newer (Dart 3.13+), then generate the native platform
projects and fetch dependencies:

```sh
bash scripts/bootstrap_platforms.sh
flutter pub get
```

Run on Windows with `flutter run -d windows`, or build an Android APK with
`flutter build apk`. Android development also requires the Android SDK and a
configured device/emulator.

Open **Model settings** in the app, choose a provider, then enter its model ID
and API key before sending a coding task. Claude uses Anthropic's native API;
GPT and DeepSeek use OpenAI-compatible chat completions.

## Downloadable installers

The **Build installers** workflow creates an Android APK and a Windows setup
installer. Update `version` in `pubspec.yaml`, then push the matching `vX.Y.Z`
tag to build both and attach them to a GitHub Release. You can also run the
workflow manually and download the installers from that Actions run's
artifacts. The APK is suitable for sideloading; configure a persistent Android
release keystore before distributing updates, and expect Windows SmartScreen to
warn because the setup executable is not code-signed.

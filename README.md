# Android and Windows Coding Agent

A Flutter coding-agent client for local workspaces on Windows and selected source
files on Android. It supports OpenAI GPT and DeepSeek through their
OpenAI-compatible APIs, and Anthropic Claude through the Messages API.

## Install

[![Download full install bundle](https://img.shields.io/badge/Download-Full_Install_Bundle-5C4B8A?logo=github&logoColor=white)](https://github.com/timbea6-creator/android-windows-coding-agent/releases/latest/download/Local-Coding-Agent-Full-Bundle.zip)
[![Install Android](https://img.shields.io/badge/Install-Android_APK-3DDC84?logo=android&logoColor=white)](https://github.com/timbea6-creator/android-windows-coding-agent/releases/latest/download/Local-Coding-Agent-Android.apk)
[![Install Windows](https://img.shields.io/badge/Install-Windows-0078D4?logo=windows&logoColor=white)](https://github.com/timbea6-creator/android-windows-coding-agent/releases/latest/download/Local-Coding-Agent-Windows-Setup.exe)

The full install bundle ZIP contains all project files in one folder, plus the
Android APK and Windows installer in its `installers` subfolder. Open
`INSTALL.txt` inside the extracted folder for installation steps. The separate
buttons download only the selected platform installer. The bundle includes
hidden project files such as `.github` and `.gitignore`; it excludes Git history
and generated build/cache folders.

## What it does

- On Windows, opens a workspace folder, loads up to 50 supported text files
  (64 KiB each), proposes complete-file edits, and writes them only after you
  approve the preview.
- On Android, imports up to 50 text files from the system document picker.
  After approving edits, the Android save dialog opens for each changed file.
  Canceled or unsaved files remain queued for export. Android shell/build
  execution is intentionally not part of this first version.
- **Paste Python code** adds a `.py` file directly to the coding workspace on
  either platform. Paste source into the code page, choose a workspace-relative
  filename, then describe what software change you want. On Windows the new
  file is written into the chosen workspace; on Android it is staged for the
  normal save/export flow. Existing Python files also load from opened folders
  or selected files, so the agent can work with multi-file Android and Windows
  projects. Review every proposed change before applying it.
- The **Python IDE** has a Windows project-file browser, editable tabs, save,
  run, and a built-in `pdb` debugger with step/next/continue controls. Its
  PowerShell terminal and Python processes run as your Windows user and are not
  sandboxed; you start them explicitly, and the AI cannot issue terminal input.
  Android has a lighter file picker/editor with save-to-file support and no
  embedded terminal or debugger.
- In the Python IDE, ask the agent to create programs or reusable `.py` modules.
  Review and approve generated files before saving them in the workspace; those
  saved files can be included in later coding requests. The agent does not run
  generated Python code.
- Sends the selected workspace files and your prompt to the configured model
  endpoint. Do not select files you do not want to share with that provider.
- Stores the endpoint, model name, and API key using platform secure storage.
- **Connections** provides ten general named model/inference slots plus a
  dedicated device-defense agent slot, each with its own
  API protocol, endpoint, model ID, and secure API key. OpenAI-compatible hosted
  providers and local inference servers can use the same endpoint protocol;
  Anthropic uses its Messages API. AI chat can switch among configured slots,
  and a separately selected slot can review coding drafts as a collaborating
  agent. Give each slot reusable role instructions to create named agents.
- The dedicated device-defense slot is prepared to review security reports you
  provide and suggest defensive next steps. Device-wide security scanning is not
  implemented.
- **Agent team** runs two or three selected agents sequentially on a coding goal.
  Each reviewer receives the prior draft; all selected agents receive the task
  and loaded workspace files. The app asks before making provider requests, may
  incur API charges, and requires your separate approval before applying code.
- **AI chat** lets you hold a conversation with any configured slot. Edit the
  lesson text and explicitly save it to memory; saved lessons can inform coding
  requests when memory is enabled. Chat history stays in the current app session
  and is isolated by connection slot. Saving a lesson is retrieval memory, not
  model-weight training.
- To use an LLM you are building, select **Custom OpenAI-compatible** in Model
  Connections and enter its chat-completions endpoint and model ID. An API key is
  optional for Custom/local endpoints. Use AI chat to converse with it; to have
  the agent edit the LLM project, open that project's source as the coding
  workspace and review/approve each proposed change.
- Get provider keys from the [OpenAI API key page](https://platform.openai.com/api-keys)
  or [DeepSeek API key page](https://platform.deepseek.com/api_keys), then add
  them to the matching Connection slot.
- The Windows IDE terminal starts only after confirmation and accepts commands
  you enter yourself. Commands run with your Windows account.
- The **Run** action executes only a source file you choose from the selected
  Windows workspace, using Python, Node.js, Dart, or Java installed on PATH.
  Every run requires your confirmation and executes with your Windows account;
  this is not a security sandbox, so only run code you trust. The AI and
  collaborating agents cannot start it. On Android, **Open with app** shares
  only the selected source file through the Android app chooser; the other app
  is responsible for interpreting or running it.
- On startup, the app checks every configured connection using a model-list
  request (not a chat prompt), reopens the last selected Windows workspace, and
  reports connection or file-loading problems in Agent hub. Android pending
  file saves are restored and validated; Android source files must be selected
  again after reopening the app.
- **Agent hub** automatically checks a fixed list of known AI apps and local
  inference API endpoints on this device. It does not scan the network or project
  files. Detected local OpenAI-compatible model endpoints and model IDs are shown
  for review; confirm **Load found local models** before adding profiles to
  Connections. Installed ChatGPT/Claude/Gemini apps are reported as installed
  apps only; they cannot be remotely controlled unless they expose a compatible
  API.
- Startup model-folder discovery checks only the standard Hugging Face cache
  and folders you explicitly add; it never scans the whole device. Review a
  discovered model and confirm **Use model** before selecting its local folder
  for training. The model stays on-device.
- The Agent hub can start a token-protected OpenAI-compatible chat endpoint
  bound to loopback on this device. Agents with custom API endpoint settings can
  connect using the displayed URL and temporary key. It forwards chat to the
  configured model, does not expose file tools or run commands, and stops when
  you stop the hub or close the app. It is not reachable by other devices.

The agent never runs model-generated commands. Review each proposed file change
before applying it.

Coding requests use general software-engineering practices: inspect supplied
files, diagnose root causes, match project conventions, make the smallest
complete change, consider edge cases and security, and suggest focused tests
when relevant. This uses common coding-agent practices rather than imitating a
specific model's proprietary style. The model cannot see files you did not
select, run tools, or verify tests; it must report missing context and
validation limits instead of claiming work it did not do.

To let the agent edit its own source, open the repository containing this app
as the workspace (or select its source files on Android) and describe the
requested change. It previews complete proposed files and writes/exports them
only after your approval. The running app does not rebuild or replace itself;
build and install the approved source changes separately.

## Memory, research, and local fine-tuning

- Coding prompts and responses, approved edits, and research summaries are saved
  in the app's private support `memory` folder unless you select another memory
  folder. Saved memory is only sent to a model when enabled; saved data is not
  encrypted by the app.
- The Memory page can export the complete memory as JSON to a folder you choose
  and import that JSON on another install. Import merges records and skips IDs
  already present.
- Choose a main folder on the Memory page to use it as the primary memory
  location. Existing private memory is copied there when first moved. Create
  nested subfolders and switch between them; each folder has its own memory file.
  If you do not choose a folder, the app creates a private `memory` folder inside
  its application-support directory on first launch.
- In **Memory**, import coding files or notes from another AI to draft reusable
  lessons. Review and edit each proposal before accepting it. Only accepted
  lessons, explicitly imported examples, and approved code edits are included
  in future coding context; unapproved drafts and research summaries are not.
  Accepted lessons are shared across GPT, Claude, DeepSeek, custom, and local
  model choices. This is retrieval-based memory, not automatic cross-model
  training or a change to model weights.
- On the Train page, import TXT or Markdown files as searchable reference memory.
  When saved memory is enabled, matching notes are provided as context to coding
  requests. JSON/JSONL AI conversation exports are imported as selectable
  fine-tuning examples. Supported pairs include OpenAI `messages`, ChatGPT
  `mapping` exports, ShareGPT `conversations`, Alpaca
  `instruction`/`input`/`output`, and `prompt`/`completion` or
  `question`/`answer`.
- Research accepts up to three URLs per request. It reads those URLs only,
  extracts page text or available YouTube captions, and sends the source text
  with your question to the selected model endpoint. A transcript can be pasted
  when a video has no available captions.
- The Train page links to Hugging Face model cards for Qwen2.5-Coder and
  DeepSeek-Coder. Select a local Hugging Face model folder and approved coding
  examples. Windows defaults to LoRA, which saves a separate adapter and leaves
  base weights unchanged; an opt-in full-weight mode saves a separate complete
  model copy without overwriting the base. Full-weight training can require
  substantial GPU memory, system memory, and disk space. Android can review
  examples and export a JSONL dataset, but cannot train or run the local model.
- Training supports local models exposed through Transformers'
  `AutoModelForCausalLM` and `AutoTokenizer`, including a compatible custom
  architecture in the selected model folder. Use the Python IDE to create or
  edit the model's `.py` modules in that folder; the folder also needs
  `config.json`, tokenizer files, and safetensors weights. Custom model Python
  code is off by default; enabling it displays a separate approval prompt before
  training, inference, or GGUF export. Custom code runs with your Windows
  account and is not sandboxed. Hosted third-party APIs cannot train their
  private model weights through these connections.

To enable Windows training and local inference, install Python and the optional
dependencies from a PowerShell terminal:

```powershell
python -m pip install -r scripts/training-requirements.txt
```

The base model must already be downloaded to the device. The app loads model
files locally and does not upload training examples or weights. If you enable
custom model code, that code runs as your Windows user and may access the
network or other files; the app cannot sandbox it.

### Use the model in other tools

- **GGUF for Ollama or LM Studio:** install/clone `llama.cpp` and its Python
  conversion requirements, then choose a LoRA adapter or full-weight model and
  the `llama.cpp` folder on the Train page. **Export portable GGUF** merges an
  adapter when needed and writes an FP16 `.gguf` file locally. Import that file
  into a compatible tool. Conversion supports the model architectures supported
  by the selected `llama.cpp` version and can require substantial disk space and
  memory.
- **Another agent on the same computer:** start local inference, choose
  **Connect another agent**, and copy the OpenAI-compatible base URL, model ID,
  and API key into that agent's provider settings. The endpoint supports
  OpenAI-compatible model listing and streaming or non-streaming chat
  completions. It binds to loopback only; other devices cannot connect to it.
- **Agent collaboration:** configure another OpenAI-compatible or Anthropic
  endpoint in **Connections** and choose its slot as the collaborating agent. For each
  coding task, the first agent drafts a result and
  the second reviews/refines it. Both endpoints receive the task and selected
  workspace files; review and approve the final proposed changes as usual.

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

Open **Connections** in the app, configure a slot with its endpoint, model ID,
and API key, then select **Test connection / load models** to verify its API key
and fetch available model IDs. ChatGPT Plus/Pro subscriptions do not provide API
access; OpenAI API keys and billing are managed separately at
`platform.openai.com`. This app connects to model APIs, not the ChatGPT website
or consumer app. Claude uses Anthropic's native API; OpenAI-compatible providers
use chat completions.

## Downloadable installers

The **Build installers** workflow creates an Android APK and a Windows setup
installer. Update `version` in `pubspec.yaml`, then push the matching `vX.Y.Z`
tag to build both and attach them to a GitHub Release. You can also run the
workflow manually and download the installers from that Actions run's
artifacts. The APK is suitable for sideloading; configure a persistent Android
release keystore before distributing updates, and expect Windows SmartScreen to
warn because the setup executable is not code-signed.

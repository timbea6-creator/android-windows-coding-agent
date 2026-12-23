# Android and Windows Coding Agent

A Flutter coding-agent client for local workspaces on Windows and selected source
files on Android. The model endpoint is configurable and OpenAI-compatible.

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
- On Windows, runs a manually entered PowerShell command in the workspace only
  after a confirmation dialog. Commands run with your Windows account.

The agent never runs model-generated commands. Review each proposed file change
before applying it.

## Build

Install Flutter 3.41 or newer (Dart 3.11+), then generate the native platform
projects and fetch dependencies:

```sh
bash scripts/bootstrap_platforms.sh
flutter pub get
```

Run on Windows with `flutter run -d windows`, or build an Android APK with
`flutter build apk`. Android development also requires the Android SDK and a
configured device/emulator.

Open **Model settings** in the app and enter an OpenAI-compatible endpoint, a
model name, and an API key before sending a coding task.

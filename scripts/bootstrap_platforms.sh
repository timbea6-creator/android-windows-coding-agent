#!/usr/bin/env bash
set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
temporary_directory="$(mktemp -d)"
trap 'rm -rf "$temporary_directory"' EXIT

flutter create \
  --platforms=android,windows \
  --project-name=android_windows_coding_agent \
  --org=com.example \
  "$temporary_directory/app"

cp -R \
  "$temporary_directory/app/android" \
  "$temporary_directory/app/windows" \
  "$temporary_directory/app/.metadata" \
  "$repo_root/"

android_root="$repo_root/android"
mkdir -p \
  "$android_root/app/src/main/kotlin/com/example/android_windows_coding_agent" \
  "$android_root/app/src/main/res/xml"
cp "$repo_root/scripts/android/MainActivity.kt" \
  "$android_root/app/src/main/kotlin/com/example/android_windows_coding_agent/MainActivity.kt"
cp "$repo_root/scripts/android/file_paths.xml" \
  "$android_root/app/src/main/res/xml/file_paths.xml"
python3 - "$android_root/app/src/main/AndroidManifest.xml" <<'PY'
from pathlib import Path
import sys

manifest = Path(sys.argv[1])
contents = manifest.read_text()
if "<queries>" not in contents:
    manifest_start = contents.find("<manifest")
    manifest_end = contents.find(">", manifest_start)
    if manifest_start < 0 or manifest_end < 0:
        raise SystemExit("Generated Android manifest has no manifest element.")
    queries = """    <queries>
        <package android:name="com.openai.chatgpt" />
        <package android:name="com.anthropic.claude" />
        <package android:name="com.google.android.apps.bard" />
        <package android:name="com.microsoft.copilot" />
        <package android:name="ai.perplexity.app.android" />
        <package android:name="ai.poe.android" />
    </queries>
"""
    contents = contents[:manifest_end + 1] + "\n" + queries + contents[manifest_end + 1:]
if "androidx.core.content.FileProvider" not in contents:
    provider = """        <provider
            android:name="androidx.core.content.FileProvider"
            android:authorities="${applicationId}.fileprovider"
            android:exported="false"
            android:grantUriPermissions="true">
            <meta-data
                android:name="android.support.FILE_PROVIDER_PATHS"
                android:resource="@xml/file_paths" />
        </provider>
"""
    if "</application>" not in contents:
        raise SystemExit("Generated Android manifest has no application element.")
    manifest.write_text(
        contents.replace("</application>", provider + "    </application>")
    )
PY

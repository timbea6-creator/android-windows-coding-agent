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

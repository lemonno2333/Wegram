#!/bin/bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
command -v xcodegen >/dev/null || {
    echo "Install XcodeGen first: brew install xcodegen" >&2
    exit 1
}
xcrun --find swift >/dev/null
if [ ! -f Config/Secrets.xcconfig ]; then
    (umask 077; cp Config/Secrets.example.xcconfig Config/Secrets.xcconfig)
fi
xcodegen generate
echo "Open Wegram.xcodeproj. Credentials are optional for building and Debug previews."
echo "For Telegram login or device signing, edit the ignored Config/Secrets.xcconfig."

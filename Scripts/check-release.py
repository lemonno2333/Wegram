#!/usr/bin/env python3
"""Check files eligible for Git upload; never print matched secret values."""
from pathlib import Path
import re
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[1]
PATTERNS = {
    "private key": rb"-----BEGIN (?:RSA |EC |OPENSSH |DSA |ENCRYPTED )?PRIVATE KEY-----[\r\n]+[A-Za-z0-9+/=\r\n]{40,}-----END (?:RSA |EC |OPENSSH |DSA |ENCRYPTED )?PRIVATE KEY-----",
    "Telegram bot token": rb"\b\d{6,12}:[A-Za-z0-9_-]{30,}\b",
    "GitHub token": rb"\b(?:gh[pousr]_[A-Za-z0-9]{30,}|github_pat_[A-Za-z0-9_]{50,})\b",
    "AWS access key": rb"\b(?:AKIA|ASIA)[A-Z0-9]{16}\b",
    "OpenAI API key": rb"\bsk-(?:proj-|svcacct-)?[A-Za-z0-9_-]{40,}\b",
    "Slack token": rb"\bxox[baprs]-[A-Za-z0-9-]{20,}\b",
    "populated Telegram build credential": rb"(?m)^[ \t]*WEGRAM_API_(?:ID|HASH)[ \t]*=[ \t]*[^\s/][^\r\n]*",
}


def findings(path, data):
    problems = []
    if len(data) > 100 * 1024 * 1024:
        problems.append("file exceeds GitHub's 100 MiB limit")
    if path.name == "Secrets.xcconfig" or set(path.parts) & {"xcuserdata", "node_modules", "build", "DerivedData"}:
        problems.append("private configuration or generated directory")
    if path.suffix.lower() in {".p8", ".p12", ".pfx", ".mobileprovision", ".session", ".pem", ".key"} or path.name.startswith(".env"):
        problems.append("credential/session file")
    for label, pattern in PATTERNS.items():
        if re.search(pattern, data):
            problems.append(label)
    return problems


def main():
    if "--self-test" in sys.argv:
        assert "populated Telegram build credential" in findings(Path("Config/Base.xcconfig"), b"WEGRAM_API_ID = 12345\n")
        assert findings(Path("Config/Base.xcconfig"), b"WEGRAM_API_ID =\nWEGRAM_API_HASH =\n") == []
        assert "Telegram bot token" in findings(Path("file.txt"), b"123456:" + b"A" * 35)
        assert findings(Path("Config/Secrets.xcconfig"), b"")
        assert "private key" in findings(Path("key.txt"), b"-----BEGIN PRIVATE KEY-----\n" + b"A" * 64 + b"\n-----END PRIVATE KEY-----")
        assert findings(Path("crypto-library"), b"-----BEGIN PRIVATE KEY-----\0") == []
        print("Release checker self-test passed.")
        return 0
    files = subprocess.check_output(
        ["git", "ls-files", "--cached", "--others", "--exclude-standard", "-z"], cwd=ROOT
    ).decode().split("\0")
    errors = []
    count = 0
    for name in sorted(set(filter(None, files))):
        path = ROOT / name
        if path.is_symlink():
            errors.append(f"{name}: symbolic link must be reviewed before upload")
            continue
        if not path.exists():
            continue
        if not path.is_file():
            continue
        count += 1
        for problem in findings(Path(name), path.read_bytes()):
            errors.append(f"{name}: {problem}")
    if errors:
        print("\n".join(errors), file=sys.stderr)
        return 1
    print(f"Checked {count} upload-eligible files: no known secret patterns, private files, or files over 100 MiB.")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())

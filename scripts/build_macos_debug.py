"""Build the local macOS Debug app in a worktree or a BuildBerth slot."""

import argparse
import hashlib
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys


ROOT = Path(__file__).resolve().parents[1]
PRODUCTS = ROOT / "build/macos/Build/Products/Debug"
LOCAL_SIGNING = ROOT / "macos/Runner/Configs/Signing.local.xcconfig"


def build(flutter):
    pub_get = [flutter, "pub", "get", "--enforce-lockfile"]
    if subprocess.run([*pub_get, "--offline"], cwd=ROOT).returncode:
        subprocess.run(pub_get, cwd=ROOT, check=True)
    subprocess.run(
        [flutter, "build", "macos", "--debug", "--no-pub"], cwd=ROOT, check=True
    )


def build_in_slot(flutter):
    berth = shutil.which("buildberth")
    if not berth:
        raise ValueError("Install BuildBerth or use make build-macos-debug.")
    if LOCAL_SIGNING.exists() or os.environ.get("XCODE_XCCONFIG_FILE"):
        raise ValueError("Use make build-macos-debug with a local Xcode configuration.")
    settings = json.loads(
        subprocess.check_output([flutter, "config", "--machine"], cwd=ROOT)
    )
    if settings.get("build-dir", "build") != "build":
        raise ValueError("Use make build-macos-debug with a custom Flutter build-dir.")

    env = os.environ.copy()
    pub_cache = Path(env.get("PUB_CACHE") or Path.home() / ".pub-cache")
    pub_cache = pub_cache.expanduser().resolve()
    if pub_cache == ROOT or ROOT in pub_cache.parents:
        raise ValueError("Set PUB_CACHE to a shared directory outside the worktree.")
    env["PUB_CACHE"] = str(pub_cache)
    identity = {
        "flutter_path": flutter,
        "flutter": json.loads(
            subprocess.check_output([flutter, "--version", "--machine"], cwd=ROOT)
        ),
        "settings": {
            name: settings.get(name)
            for name in (
                "enable-swift-package-manager",
                "enable-native-assets",
                "enable-dart-data-assets",
                "enable-macos-arm64-only",
            )
        },
        "xcode": subprocess.check_output(["xcodebuild", "-version"], text=True, cwd=ROOT),
        "pub_cache": env["PUB_CACHE"],
    }
    key = hashlib.sha256(json.dumps(identity, sort_keys=True).encode()).hexdigest()[:24]
    command = [
        berth, "run", "--project", "aidea", "--profile", f"macos-debug-v1-{key}",
        "--swift", "--keep", "build", "--keep", ".dart_tool", "--",
        sys.executable, "scripts/build_macos_debug.py", "--slot-flutter", flutter,
    ]
    os.execve(Path(berth).resolve(), command, env)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--buildberth", action="store_true")
    mode.add_argument("--slot-flutter", help=argparse.SUPPRESS)
    args = parser.parse_args()
    if sys.platform != "darwin":
        raise ValueError("This target requires macOS and Xcode.")

    flutter = args.slot_flutter or shutil.which("flutter")
    if not flutter:
        raise ValueError("Add the project's Flutter SDK to PATH.")
    flutter = str(Path(flutter).resolve())
    if args.buildberth:
        build_in_slot(flutter)
    if args.slot_flutter and (
        not os.environ.get("BUILDBERTH_COMMIT") or (ROOT / ".git").exists()
    ):
        raise ValueError("Slot builds require a BuildBerth snapshot.")
    build(flutter)
    if args.slot_flutter:
        name = (ROOT / "macos/Flutter/ephemeral/.app_filename").read_text().strip()
        app = PRODUCTS / name
        if not name or not app.is_dir():
            raise ValueError(f"The macOS Debug app is missing from {PRODUCTS}.")
        print(f"BuildBerth app: {app}", flush=True)


if __name__ == "__main__":
    try:
        main()
    except subprocess.CalledProcessError as error:
        sys.exit(error.returncode)
    except (OSError, ValueError) as error:
        sys.exit(str(error))

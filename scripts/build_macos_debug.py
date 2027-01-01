"""Build the local macOS Debug app in a worktree or a BuildBerth slot."""

import argparse
import ctypes
import errno
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile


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
        raise ValueError("BuildBerth is unavailable on PATH.")
    if LOCAL_SIGNING.exists() or LOCAL_SIGNING.is_symlink() or os.environ.get("XCODE_XCCONFIG_FILE"):
        raise ValueError("Use make build-macos-debug with a local Xcode configuration.")
    for path in (PRODUCTS, *PRODUCTS.parents):
        if path == ROOT:
            break
        if path.is_symlink():
            raise ValueError(f"Checkout-local output path: {path.relative_to(ROOT)}")
    overrides = ROOT / "pubspec_overrides.yaml"
    if overrides.exists() or overrides.is_symlink():
        raise ValueError("Checkout-local Dart dependency overrides are present.")

    sparse = subprocess.run(
        ["git", "config", "--bool", "core.sparseCheckout"], capture_output=True, text=True, cwd=ROOT
    )
    if sparse.stdout.strip() == "true":
        raise ValueError("Sparse checkouts require a native build.")

    changes = subprocess.check_output(
        ["git", "--no-optional-locks", "status", "--porcelain", "--untracked-files=normal"],
        text=True, cwd=ROOT,
    )
    if re.search(r"^(?:\?\?|DD|AU|UD|UA|DU|AA|UU) ", changes, re.MULTILINE):
        raise ValueError("Untracked files or unresolved conflicts are present.")

    indexed = subprocess.check_output(["git", "ls-files", "-v", "-z"], cwd=ROOT)
    if any(path[:1] == b"S" or path[:1].islower() for path in indexed.split(b"\x00")):
        raise ValueError("Git index hides local changes.")

    help_text = subprocess.check_output([berth, "run", "--help"], stderr=subprocess.STDOUT, text=True)
    if not re.search(r"^[ \t]+-{1,2}worktree(?:\s|$)", help_text, re.MULTILINE):
        raise ValueError("BuildBerth does not support worktree snapshots.")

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
        "--swift", "--worktree", "--keep", "build", "--keep", ".dart_tool", "--",
        sys.executable, "scripts/build_macos_debug.py", "--slot-flutter", flutter,
        "--publish-to", str(PRODUCTS),
    ]
    os.chdir(ROOT)
    os.execve(Path(berth).resolve(), command, env)


def publish_app(app, products):
    products.mkdir(parents=True, exist_ok=True)
    destination = products / app.name
    # Clone on APFS and keep internal framework symlinks intact.
    with tempfile.TemporaryDirectory(prefix=".buildberth-", dir=products) as directory:
        staged = Path(directory) / app.name
        subprocess.run(["cp", "-cRpP", str(app), str(staged)], check=True)
        try:
            staged.rename(destination)
        except OSError as error:
            if error.errno not in (errno.EEXIST, errno.ENOTEMPTY):
                raise
            # Atomically exchange two populated bundles on the caller's filesystem.
            rename_swap = 0x00000002  # RENAME_SWAP in Darwin's sys/stdio.h
            rename = ctypes.CDLL(None, use_errno=True).renamex_np
            rename.argtypes = [ctypes.c_char_p, ctypes.c_char_p, ctypes.c_uint]
            if rename(os.fsencode(staged), os.fsencode(destination), rename_swap):
                error_number = ctypes.get_errno()
                raise OSError(error_number, os.strerror(error_number), destination) from error
    print(f"Built macOS Debug app: {destination}", flush=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--buildberth", action="store_true", help="try the shared build pool (default)")
    mode.add_argument("--native", action="store_true", help="build in this checkout")
    mode.add_argument("--slot-flutter", help=argparse.SUPPRESS)
    parser.add_argument("--publish-to", type=Path, help=argparse.SUPPRESS)
    args = parser.parse_args()
    if sys.platform != "darwin":
        raise ValueError("This target requires macOS and Xcode.")

    if args.publish_to is not None and (not args.slot_flutter or not args.publish_to.is_absolute()):
        raise ValueError("Publishing requires a slot build and an absolute output path.")

    flutter = args.slot_flutter or shutil.which("flutter")
    if not flutter:
        raise ValueError("Add the project's Flutter SDK to PATH.")
    flutter = str(Path(flutter).resolve())
    if (not args.slot_flutter and not args.native and not os.environ.get("CI")
            and os.environ.get("AIDEA_BUILDBERTH") != "0"):
        try:
            build_in_slot(flutter)
        except (OSError, ValueError, subprocess.CalledProcessError) as error:
            print(f"BuildBerth: {error} Building in the current checkout.", file=sys.stderr)
    if args.slot_flutter and (
        not os.environ.get("BUILDBERTH_COMMIT") or (ROOT / ".git").exists()
    ):
        raise ValueError("Slot builds require a BuildBerth snapshot.")
    build(flutter)
    if args.slot_flutter:
        name = (ROOT / "macos/Flutter/ephemeral/.app_filename").read_text().strip()
        app = PRODUCTS / name
        if Path(name).name != name or app.suffix != ".app" or not app.is_dir():
            raise ValueError(f"The macOS Debug app is missing from {PRODUCTS}.")
        if args.publish_to is not None:
            publish_app(app, args.publish_to)
        print(f"BuildBerth app: {app}", flush=True)


if __name__ == "__main__":
    try:
        main()
    except subprocess.CalledProcessError as error:
        sys.exit(error.returncode)
    except (OSError, ValueError) as error:
        sys.exit(str(error))

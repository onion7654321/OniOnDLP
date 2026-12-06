"""Build and package on the native target system."""
import argparse
import os
import platform
import shutil
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT))
from app import __version__ as VERSION


def run(*args):
    subprocess.run([str(a) for a in args], cwd=ROOT, check=True)


def build():
    args = ["flet", "pack", "main.py", "--name", "OniOnDLP", "--yes", "--add-data", "assets:assets"]
    if sys.platform == "win32":
        # Windows version resources need four numeric parts.
        win_version = ".".join((VERSION.split(".") + ["0"] * 4)[:4])
        args += ["--onedir", "--icon", "assets/logo.ico", "--product-name", "OniOnDLP", "--file-version", win_version, "--product-version", win_version]
    elif sys.platform == "darwin":
        args += ["--icon", "assets/logo.icns", "--bundle-id", "io.github.onion7654321.oniondlp", "--product-name", "OniOnDLP", "--product-version", VERSION]
    if sys.platform.startswith("linux"):
        args += ["--onedir"]
    run(*args)
    if sys.platform.startswith("linux"):
        output = ROOT / "dist" / "OniOnDLP"
        if output.is_file():
            temporary = output.with_name("OniOnDLP.bin")
            output.rename(temporary)
            output.mkdir()
            temporary.rename(output / "OniOnDLP")


def package():
    release = ROOT / "release"
    release.mkdir(exist_ok=True)
    dist = ROOT / "dist"
    arch = platform.machine().lower()
    if sys.platform == "win32":
        from package_release import package as portable
        portable(ROOT)
        iscc = shutil.which("ISCC.exe") or next(
            (
                str(path) for path in [
                    Path(r"C:\Program Files\Inno Setup 7\ISCC.exe"),
                    Path(r"C:\Program Files (x86)\Inno Setup 7\ISCC.exe"),
                    Path(r"C:\Program Files\Inno Setup 6\ISCC.exe"),
                    Path(r"C:\Program Files (x86)\Inno Setup 6\ISCC.exe"),
                ]
                if path.is_file()
            ),
            None,
        )
        if not iscc:
            raise RuntimeError("Inno Setup 6 or 7 is required.")
        run(iscc, f"/DVersion={VERSION}", "packaging/windows.iss")
    elif sys.platform == "darwin":
        app = dist / "OniOnDLP.app"
        if not app.is_dir():
            raise FileNotFoundError(app)
        tag = "ARM64" if arch in {"arm64", "aarch64"} else "Intel"
        staging = ROOT / "build" / "dmg-stage"
        if staging.exists():
            shutil.rmtree(staging)
        staging.mkdir(parents=True)
        run("ditto", app, staging / "OniOnDLP.app")
        (staging / "Applications").symlink_to("/Applications")
        run("hdiutil", "create", "-ov", "-volname", "OniOnDLP", "-srcfolder", staging, "-format", "UDZO", release / f"OniOnDLP-{VERSION}-macOS-{tag}.dmg")
    elif sys.platform.startswith("linux"):
        run("bash", "scripts/package_linux.sh", VERSION)
    else:
        raise RuntimeError("Unsupported platform")
    run(sys.executable, "scripts/release_checksums.py")


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--package-only", action="store_true")
    parser.add_argument("--clean", action="store_true", help="Remove old build and release output first")
    args = parser.parse_args()
    if args.clean and args.package_only:
        parser.error("--clean cannot be combined with --package-only")
    if args.clean:
        # Old builds can leave DLLs and release files behind.
        for folder in ("build", "dist", "release"):
            path = ROOT / folder
            if path.exists():
                shutil.rmtree(path)
    if not args.package_only:
        run(sys.executable, "-m", "unittest", "discover", "-s", "tests", "-q")
        build()
    package()

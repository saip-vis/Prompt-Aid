"""Install local helpers and link the default installation to the built app."""
import argparse
from pathlib import Path
import shutil
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
DEFAULT = Path.home() / ".codex/skills/prompt-aid"
APP = "Prompt Aid.app"
parser = argparse.ArgumentParser()
parser.add_argument("--destination", type=Path, default=DEFAULT)
parser.add_argument("--no-build", action="store_true")
args = parser.parse_args()
if not args.no_build:
    subprocess.run([str(ROOT / "native/build.sh")], check=True)
source = ROOT / "skill/prompt-aid"
dest = args.destination.expanduser()
if dest.resolve() == source.resolve():
    raise SystemExit("Choose a separate installation directory.")
local = dest.resolve() == DEFAULT.resolve()
bundle = source / APP
target = dest / APP
if not (bundle / "Contents/MacOS/PromptAidBuild").is_file():
    raise SystemExit("Build Prompt Aid before installing.")
ignore = shutil.ignore_patterns("__pycache__", "*.pyc", APP)
if dest.exists():
    backup = Path(tempfile.mkdtemp(prefix="prompt-aid-install-backup-")) / "prompt-aid"
    shutil.copytree(dest, backup, symlinks=True, ignore=ignore)
    if target.is_symlink():
        (backup / "previous-link.txt").write_text(str(target.readlink()))
    elif target.exists():
        shutil.move(str(target), str(backup / "Prompt Aid.app.saved"))
    print("Previous installation backed up to", backup)
dest.mkdir(parents=True, exist_ok=True)
shutil.copytree(source, dest, dirs_exist_ok=True, ignore=ignore)
if target.is_symlink():
    target.unlink()
if local:
    target.symlink_to(bundle, target_is_directory=True)
else:
    shutil.copytree(bundle, target)
print("Installed Prompt Aid app, skill, and retrieval helpers at", dest)

"""Runs the unit tests like CI does, on a copy of the checkout in memory.

Lux reads the whole repository before each run, which takes minutes on a Windows drive, and writes to it.
"""

import os
import shutil
import subprocess
import sys
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

CHECKOUT = Path("/checkout")
COPY = Path("/copy")
SPEC_FILE_LIST = Path("/tmp/spec_files.txt")
THREADS = 32  # more than the CPU needs, because they mostly wait for the host's drive

# The copy has links to these, which are most of the repository's size. The models in objects3d are copied, because the
# specs look for them thousands of times.
LINKED_FOLDERS = (
    "anims/",
    "bitmaps/",
    "fonts/",
    "icons/",
    "luaui/images/",
    "music/",
    "sounds/",
    "unitpics/",
    "unittextures/",
)


def is_on_disk(file):
    return (CHECKOUT / file).is_file()


def copy_file(file):
    if not file.startswith(LINKED_FOLDERS):
        (COPY / file).parent.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(CHECKOUT / file, COPY / file)


if is_on_disk(".git"):
    sys.exit("This needs a normal clone: a git worktree keeps its git data in a folder that the container cannot see.")

# Includes files that are not committed yet. Git also lists deleted files and submodules. is_on_disk leaves them out.
list_files = ["git", "-c", f"safe.directory={CHECKOUT}", "ls-files", "-z", "--cached", "--others", "--exclude-standard"]
output = subprocess.run(list_files, cwd=CHECKOUT, check=True, stdout=subprocess.PIPE).stdout.decode()
listed = sorted(set(output.split("\0")) - {""})
with ThreadPoolExecutor(THREADS) as pool:
    files = [file for file, exists in zip(listed, pool.map(is_on_disk, listed)) if exists]
    list(pool.map(copy_file, files))
for folder in LINKED_FOLDERS:
    (COPY / folder).symlink_to(CHECKOUT / folder)
SPEC_FILE_LIST.write_text("".join(f"{file}\n" for file in files))

os.chdir(COPY)
os.environ.update(
    PWD=str(COPY),
    SPEC_FILE_LIST=str(SPEC_FILE_LIST),
    LUA_INIT=f"@{COPY}/.github/recoil-lua/busted_modules.lua",
)
os.execvp("lx", ["lx", "--lua-version", "5.1", "test", *sys.argv[1:]])

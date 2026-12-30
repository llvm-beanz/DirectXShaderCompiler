#!/usr/bin/env python3
"""Reconstruct LLVM/Clang history in DXC's layout and attach DXC's history.

DXC's history begins at a single root commit (6ee4074a, "first commit") that
contains a heavily modified llvmorg-3.7.0 snapshot. This script creates a new
repository that contains:

  1. ``llvm-3.7``: llvm-project history up to an upstream tag, filtered to
     just the llvm and clang sub-projects and remapped to DXC's layout:

         llvm/   -> /
         clang/  -> tools/clang/

  2. ``dxc``: DXC's history connected to the reconstructed history, so that
     ``git log``/``git blame`` can follow code back into upstream LLVM.

The connection method is selected by ``--mode``:

  rewrite  (default) Graft DXC's root commit onto the tip of ``llvm-3.7`` and
           rewrite DXC's history permanently. DXC commit hashes change. The
           first DXC commit's diff shows exactly what DXC changed relative to
           upstream.
  replace  Same graft, but with ``git replace --graft`` only. DXC commit
           hashes are preserved; the graft lives in refs/replace/ and is
           honored by local git commands (it must be pushed/fetched
           explicitly to be shared).
  merge    Create a merge commit on top of DXC's tip with the reconstructed
           history as a second parent. No hashes change, but blame of
           DXC-era code still stops at DXC's root commit.

Requirements: git and git-filter-repo (``pip install git-filter-repo``).

Example:
  python utils/rebuild-llvm-history.py \\
      --llvm-project ~/dev/llvm-project --output ~/dev/dxc-full-history
"""

import argparse
import os
import shutil
import subprocess
import sys

DXC_ROOT_COMMIT = "6ee4074a4b43fa23bf5ad27e4f6cafc6b835e437"
DEFAULT_LLVM_URL = "https://github.com/llvm/llvm-project.git"
UPSTREAM_BRANCH = "llvm-3.7"
DXC_BRANCH = "dxc"
DXC_ORIGINAL_BRANCH = "dxc-original"


def log(msg):
    print(f"==> {msg}", flush=True)


def git(repo, *args, capture=True, check=True):
    cmd = ["git", "-C", repo, *args]
    result = subprocess.run(
        cmd, check=False, text=True,
        stdout=subprocess.PIPE if capture else None)
    if check and result.returncode != 0:
        sys.exit(f"error: command failed ({result.returncode}): "
                 f"{' '.join(cmd)}")
    return result.stdout.strip() if capture else None


def filter_repo(repo, *args):
    cmd = [sys.executable, "-m", "git_filter_repo", "--force", *args]
    log(" ".join(cmd))
    if subprocess.run(cmd, cwd=repo).returncode != 0:
        sys.exit("error: git filter-repo failed")


def check_filter_repo():
    result = subprocess.run(
        [sys.executable, "-m", "git_filter_repo", "--version"],
        stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    if result.returncode != 0:
        sys.exit("error: git-filter-repo is required "
                 "(pip install git-filter-repo)")


def is_local_repo(path):
    return os.path.isdir(path)


def rebuild_upstream(out, llvm_project, tag):
    """Fetch upstream history at `tag` and rewrite it into DXC's layout."""
    log(f"Fetching {tag} from {llvm_project}")
    git(out, "fetch", "--no-tags", llvm_project,
        f"+refs/tags/{tag}:refs/tags/{tag}", capture=False)
    commit = git(out, "rev-parse", f"refs/tags/{tag}^{{commit}}")
    git(out, "update-ref", f"refs/heads/{UPSTREAM_BRANCH}", commit)
    git(out, "update-ref", "-d", f"refs/tags/{tag}")
    git(out, "symbolic-ref", "HEAD", f"refs/heads/{UPSTREAM_BRANCH}")

    log("Rewriting llvm/ -> / and clang/ -> tools/clang/")
    # Filters must precede renames since filter-repo applies them in order
    # to the progressively renamed path. clang/ is renamed before llvm/ so a
    # path is never renamed twice. llvm/tools/clang is excluded because the
    # monorepo has a gitlink there (from an svn:externals in r95667) that
    # would otherwise replace (and later delete) the relocated clang tree.
    filter_repo(out,
                "--refs", f"refs/heads/{UPSTREAM_BRANCH}",
                "--path-regex", r"^(clang/|llvm/(?!tools/clang(/|$)))",
                "--path-rename", "clang/:tools/clang/",
                "--path-rename", "llvm/:",
                "--replace-refs", "delete-no-add")
    tip = git(out, "rev-parse", f"refs/heads/{UPSTREAM_BRANCH}")
    count = git(out, "rev-list", "--count", tip)
    log(f"{UPSTREAM_BRANCH} = {tip} ({count} commits)")
    return tip


def attach_dxc(out, dxc, dxc_ref, dxc_root, upstream_tip, mode):
    log(f"Fetching DXC {dxc_ref} from {dxc}")
    git(out, "fetch", "--no-tags", dxc,
        f"+{dxc_ref}:refs/heads/{DXC_ORIGINAL_BRANCH}", capture=False)
    dxc_tip = git(out, "rev-parse", f"refs/heads/{DXC_ORIGINAL_BRANCH}")

    root = git(out, "rev-parse", "--verify", "--quiet",
               f"{dxc_root}^{{commit}}", check=False)
    if not root:
        sys.exit(f"error: DXC root commit {dxc_root} not found; is the DXC "
                 "repository a shallow clone?")
    if subprocess.run(["git", "-C", out, "merge-base", "--is-ancestor",
                       root, dxc_tip]).returncode != 0:
        sys.exit(f"error: {root} is not an ancestor of {dxc_ref}")
    if git(out, "rev-list", "--parents", "-n1", root).split()[1:]:
        sys.exit(f"error: {root} is not a root commit")

    if mode == "merge":
        tree = git(out, "rev-parse", f"{dxc_tip}^{{tree}}")
        msg = (f"Merge reconstructed LLVM/Clang history ({UPSTREAM_BRANCH})"
               "\n\nThis merge connects DXC's history to the upstream "
               "llvm-project\nhistory it was forked from. The tree is "
               "unchanged from DXC.\n")
        merge = subprocess.run(
            ["git", "-C", out, "commit-tree", tree,
             "-p", dxc_tip, "-p", upstream_tip],
            input=msg, text=True, stdout=subprocess.PIPE, check=True
        ).stdout.strip()
        git(out, "update-ref", f"refs/heads/{DXC_BRANCH}", merge)
    else:
        log(f"Grafting {root[:12]} onto {upstream_tip[:12]}")
        git(out, "replace", "--force", "--graft", root, upstream_tip)
        git(out, "update-ref", f"refs/heads/{DXC_BRANCH}", dxc_tip)
        if mode == "rewrite":
            # fast-export honors the replace ref, baking the graft into the
            # rewritten commits; delete-no-add then drops the replace ref.
            filter_repo(out,
                        "--refs", f"refs/heads/{DXC_BRANCH}",
                        "--proceed",
                        "--replace-refs", "delete-no-add")
            git(out, "update-ref", "-d", f"refs/replace/{root}",
                check=False)

    git(out, "symbolic-ref", "HEAD", f"refs/heads/{DXC_BRANCH}")
    git(out, "reset", "--hard", "--quiet", capture=False)
    tip = git(out, "rev-parse", f"refs/heads/{DXC_BRANCH}")
    log(f"{DXC_BRANCH} = {tip}")


def main():
    parser = argparse.ArgumentParser(
        description=__doc__,
        formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument(
        "--llvm-project", default=DEFAULT_LLVM_URL,
        help="llvm-project repository path or URL containing the tag "
             f"(default: {DEFAULT_LLVM_URL})")
    parser.add_argument("--tag", default="llvmorg-3.7.0",
                        help="upstream tag to rebuild (default: %(default)s)")
    parser.add_argument(
        "--dxc", default=os.path.dirname(os.path.dirname(
            os.path.abspath(__file__))),
        help="DXC repository path or URL (default: this repository)")
    parser.add_argument("--dxc-ref", default="HEAD",
                        help="DXC ref to import (default: %(default)s)")
    parser.add_argument("--dxc-root", default=DXC_ROOT_COMMIT,
                        help="DXC's root commit (default: %(default)s)")
    parser.add_argument("--mode", choices=["rewrite", "replace", "merge"],
                        default="rewrite",
                        help="how to attach DXC history (default: "
                             "%(default)s); see description above")
    parser.add_argument("--skip-dxc", action="store_true",
                        help="only rebuild the upstream history")
    parser.add_argument("--output", required=True,
                        help="new repository to create")
    parser.add_argument("--force", action="store_true",
                        help="delete --output if it already exists")
    args = parser.parse_args()

    check_filter_repo()

    out = os.path.abspath(args.output)
    if os.path.exists(out):
        if not args.force:
            sys.exit(f"error: {out} exists (use --force to replace it)")
        log(f"Removing {out}")

        # Git marks pack files read-only, which blocks deletion on Windows.
        def make_writable(func, path, _):
            os.chmod(path, 0o700)
            func(path)
        shutil.rmtree(out, onerror=make_writable)

    llvm_project = args.llvm_project
    if is_local_repo(llvm_project):
        llvm_project = os.path.abspath(llvm_project)
    dxc = args.dxc
    if is_local_repo(dxc):
        dxc = os.path.abspath(dxc)

    log(f"Creating {out}")
    subprocess.run(["git", "init", "--quiet", out], check=True)
    # Avoid CRLF conversion of checked-out files on Windows.
    git(out, "config", "core.autocrlf", "false")
    # Upstream history contains Windows-reserved names (e.g.
    # test/Object/Inputs/AUX), which fast-import rejects on Windows by
    # default. DXC's own trees don't contain these, so its checkout is safe.
    git(out, "config", "core.protectNTFS", "false")

    upstream_tip = rebuild_upstream(out, llvm_project, args.tag)
    if not args.skip_dxc:
        attach_dxc(out, dxc, args.dxc_ref, args.dxc_root, upstream_tip,
                   args.mode)

    git(out, "gc", "--prune=now", "--quiet", capture=False)
    log("Done")


if __name__ == "__main__":
    main()

#!/usr/bin/env python3
"""Prepare an optional Bazel rc for hosts where LaunchServices cannot enumerate Xcode."""
import os
from pathlib import Path
import shlex
import shutil
import subprocess
import sys

REPO = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(REPO / "build-system" / "Make"))
from BazelLocation import locate_bazel


def main():
    os.chdir(REPO)
    developer = os.environ.get("DEVELOPER_DIR") or subprocess.check_output(
        ["xcode-select", "-p"], text=True
    ).strip()
    developer = Path(developer).resolve()
    if developer.suffix == ".app":
        developer /= "Contents/Developer"
    if developer.parts[-2:] != ("Contents", "Developer") or not (developer / "usr/bin/xcodebuild").is_file():
        sys.exit("Select the full Xcode installation with xcode-select or DEVELOPER_DIR.")
    ninja = shutil.which("ninja")
    if not ninja:
        sys.exit("Install Ninja and put it on PATH.")

    bazel = Path(locate_bazel(str(REPO), None, None))
    dest = REPO / "build-input/catalyst-restricted"
    unpack = dest / bazel.name
    unpack.mkdir(parents=True, exist_ok=True)
    subprocess.run(["unzip", "-oq", str(bazel), "embedded_tools/*", "-d", str(unpack)], check=True)
    tools = unpack / "embedded_tools"
    locator = tools / "tools/osx/xcode_locator.m"
    original = locator.read_text()
    marker = "      cfBundleID, &cfError));\n"
    if original.count(marker) != 1:
        sys.exit(f"Xcode locator changed in {bazel.name}. Check the selected-Xcode fallback.")
    # Only the private copy is changed. Keep upstream's bundle identifier/version checks.
    locator.write_text(original.replace(marker, marker + '''
  if (!array.count) {
    NSString *developer = NSProcessInfo.processInfo.environment[@"DEVELOPER_DIR"];
    if (developer.length && [developer hasSuffix:@"/Contents/Developer"]) {
      NSString *bundlePath = developer.stringByDeletingLastPathComponent.stringByDeletingLastPathComponent;
      array = @[[NSURL fileURLWithPath:bundlePath isDirectory:YES]];
    }
  }
'''.lstrip("\n")))
    path = os.pathsep.join([str(Path(ninja).resolve().parent), "/usr/bin", "/bin", "/usr/sbin", "/sbin"])
    swift_cache = dest / "swift-cache"
    clang_cache = dest / "clang-cache"
    for cache in [swift_cache, clang_cache]:
        cache.mkdir(exist_ok=True)
    settings = [
        ("common", f"--override_repository=bazel_tools={tools}"),
        ("common", f"--repo_env=DEVELOPER_DIR={developer}"),
        ("common", f"--repo_env=SWIFT_MODULECACHE_PATH={swift_cache}"),
        ("common", f"--repo_env=CLANG_MODULE_CACHE_PATH={clang_cache}"),
        ("build", f"--action_env=PATH={path}"),
        ("build", f"--action_env=DEVELOPER_DIR={developer}"),
        ("build", f"--host_action_env=DEVELOPER_DIR={developer}"),
    ]
    rc = dest / "bazelrc"
    rc.write_text("".join(f"{command} {shlex.quote(option)}\n" for command, option in settings))
    print(rc)


if __name__ == "__main__":
    main()

#!/usr/bin/env python3
"""Generate Catalyst's Bazel dependency graph, platform-independent sources and Info.plist inputs."""
import argparse
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile

TOOLS = Path(__file__).resolve().parent
CATALYST = TOOLS.parent
REPO = CATALYST.parent
sys.path.insert(0, str(REPO / "build-system" / "Make"))
from BazelLocation import locate_bazel
from BuildConfiguration import build_configuration_from_json

# The native build produces these headers together with their Mac Catalyst archives.
NATIVE_RULES = {
    "//submodules/ffmpeg:libffmpeg_build",
    "//third-party/dav1d:dav1d_build",
    "//third-party/libvpx:libvpx_build",
    "//third-party/mozjpeg:mozjpeg_build",
    "//third-party/opus:opus_build",
    "//third-party/svt-av1:svt_av1_build",
    "//third-party/td:td_build",
    "//third-party/wallet-engine:wallet_engine_swift_bindings",
    "//third-party/webp:webp_build",
}
PLIST_TARGETS = [
    "//Telegram:TelegramInfoPlist", "//Telegram:BuildNumberInfoPlist",
    "//Telegram:VersionInfoPlist", "//Telegram:RequiredDeviceCapabilitiesPlist",
    "//Telegram:UrlTypesInfoPlist",
]


def write_configuration(path, bazel, config):
    path.mkdir(parents=True, exist_ok=True)
    (path / "MODULE.bazel").write_text('module(name = "build_configuration")\n')
    (path / "BUILD").write_text("")
    (path / "provisioning").mkdir(exist_ok=True)
    # Unconfigured bazel query visits extension branches even with extensions disabled.
    # Empty filegroups satisfy their graph labels; no signing action uses them.
    examples = REPO / "build-system" / "example-configuration" / "provisioning"
    profiles = {p.name for p in examples.glob("*.mobileprovision")} | {"WidgetRuntime.mobileprovision"}
    (path / "provisioning" / "BUILD").write_text(
        "package(default_visibility = [\"//visibility:public\"])\n" +
        "".join(f"filegroup(name = {json.dumps(name)})\n" for name in sorted(profiles))
    )
    cfg = build_configuration_from_json(str(config))
    cfg.write_to_variables_file(bazel, True, "development", str(path / "variables.bzl"))


def main():
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--configuration", type=Path, required=True, help="developer's Telegram build JSON")
    ap.add_argument("--output-user-root", type=Path, help="separate Bazel output and download directory")
    ap.add_argument("--bazelrc", type=Path, help="additional local Bazel startup and build settings")
    ap.add_argument("--jobs", type=int, default=5)
    ap.add_argument("--build-number", type=int, default=1)
    args = ap.parse_args()
    config = args.configuration.resolve(strict=True)
    root = args.output_user_root.resolve() if args.output_user_root else None
    rc = args.bazelrc.resolve(strict=True) if args.bazelrc else None
    os.chdir(REPO)
    bazel = locate_bazel(str(REPO), None, None)
    build_config = REPO / "build-input" / "catalyst-configuration"
    write_configuration(build_config, bazel, config)
    command = [bazel]
    if root:
        command.append(f"--output_user_root={root}")
    if rc:
        command.append(f"--bazelrc={rc}")
    config_flag = f"--override_module=build_configuration={build_config}"

    # Keep the XML and graph candidate temporary: generation may fail while a repository is being fetched.
    with tempfile.TemporaryDirectory(dir=CATALYST) as temp:
        xml = Path(temp, "deps.xml")
        output = Path(temp, "targets.json")
        with xml.open("w") as file:
            query = ["query", config_flag, "deps(//Telegram:Telegram)", "--noimplicit_deps", "--output=xml"]
            subprocess.run(command + query, stdout=file, check=True)
        converter = [sys.executable, str(TOOLS / "build_targets.py"), str(xml), str(output), str(REPO)]
        subprocess.run(converter, check=True)
        targets = json.loads(output.read_text())
        if "//Telegram:Main" not in {target["label"] for target in targets}:
            sys.exit("Telegram:Main is absent from the dependency graph.")
        output.replace(CATALYST / "targets.json")

    rule_outputs = json.loads((CATALYST / "rule-outputs.json").read_text())
    labels = set(rule_outputs) | set(PLIST_TARGETS)
    for target in targets:
        if target["kind"] in {"swift_library", "objc_library", "cc_library", "apple_resource_bundle"}:
            for attr in ("srcs_generated", "hdrs_generated", "resources_generated", "data_generated"):
                labels.update(item["generating_rule"] for item in target.get(attr, ()))
        if target["label"].startswith("//Telegram:Localizable_"):
            labels.add(target["label"])
    build = [
        "build", config_flag, "-c", "dbg", "--ios_multi_cpus=arm64", "--//Telegram:disableExtensions=True",
        f"--define=buildNumber={args.build_number}", f"--jobs={args.jobs}", *sorted(labels - NATIVE_RULES),
    ]
    subprocess.run(command + build, check=True)

    overlay = REPO / "bazel-bin"
    required = [out for outputs in rule_outputs.values() for out in outputs]
    required += ["Telegram/" + label.split(":")[1] + ".plist" for label in PLIST_TARGETS]
    missing = [name for name in required if not (overlay / name).exists()]
    if missing:
        sys.exit("Bazel overlay is missing:\n" + "\n".join(missing))
    print(f"Generated dependency graph and sources. BIN={overlay}")


if __name__ == "__main__":
    main()

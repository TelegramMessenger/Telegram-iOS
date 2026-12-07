"""Opt-in rules_apple adjustment for an ad-hoc IPA to be re-signed by ESign.

No Apple identity or provisioning profile is used. Normal builds retain the
upstream requirement. The checked-out submodule is patched locally, not moved
to a different commit; an upstream change that removes the expected guard fails.
"""
from pathlib import Path


def prepare_rules(base_path):
    path = Path(base_path) / "build-system/bazel-rules/rules_apple/apple/internal/codesigning_support.bzl"
    source = path.read_text()
    old = """    if (platform_prerequisites.platform.is_device and
        rule_descriptor.requires_signing_for_device and
        not provisioning_profile):"""
    new = """    if (platform_prerequisites.platform.is_device and
        rule_descriptor.requires_signing_for_device and
        "ayugram.unsigned" not in platform_prerequisites.features and
        not provisioning_profile):"""
    if new in source:
        return
    if source.count(old) != 1:
        raise RuntimeError("rules_apple changed: review AyuGram unsigned support before building")
    path.write_text(source.replace(old, new, 1))

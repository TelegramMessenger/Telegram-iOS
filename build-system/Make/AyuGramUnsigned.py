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
    if new not in source and source.count(old) != 1:
        raise RuntimeError("rules_apple changed: review AyuGram unsigned support before building")

    # Device applications and extensions also embed the profile in a separate
    # partial, before codesigning_support runs. Skip that partial only for our
    # explicit unsigned mode when there is no profile to embed.
    ios_path = path.parent / "ios_rules.bzl"
    ios_source = ios_path.read_text()
    old_embed = """    if platform_prerequisites.platform.is_device:
        processor_partials.append(
            partials.provisioning_profile_partial("""
    new_embed = """    if (platform_prerequisites.platform.is_device and
        (provisioning_profile or "ayugram.unsigned" not in platform_prerequisites.features)):
        processor_partials.append(
            partials.provisioning_profile_partial("""
    if ios_source.count(old_embed) + ios_source.count(new_embed) != 6:
        raise RuntimeError("rules_apple changed: review AyuGram profile embedding before building")

    # Validate both files before changing either; repeated test/build calls are safe.
    if new not in source:
        path.write_text(source.replace(old, new, 1))
    if old_embed in ios_source:
        ios_path.write_text(ios_source.replace(old_embed, new_embed))

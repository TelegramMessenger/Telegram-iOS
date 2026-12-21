# Patches to tinyasr

Our changes to tinyasr (`../tinyasr`, pinned), kept here until they are upstream (the user, 2026-12-02: "Patches in
this repo first, then upstream once stable"). `../BUILD`'s `:tinyasr_patched` copies the submodule's `src/` and
`include/` and applies them in order (`_PATCHES`); the archive, the header library and `:tinyasr_unit_tests` build from
that copy. The design: `docs/superpowers/specs/2026-12-02-tinyasr-gpu-encoder-integration-design.md`.

- Each patch is a unified diff from the crate root (`a/src/...`, `b/src/...`), applied with `patch -p1 -F0`: a patch
  whose context no longer matches fails the build. A file a patch adds goes into `_PATCH_NEW_FILES` too.
- To change one, make the tree before it and after it with `patched-copy.sh` (its header shows how) and diff them.
- On a submodule bump, every patch is redone against the new pin (or dropped once upstream has it).

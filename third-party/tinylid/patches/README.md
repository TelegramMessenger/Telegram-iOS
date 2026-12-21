# Our patches to tinylid

`BUILD`'s `tinylid_patched` copies the submodule's `src/` and `include/` under `patched/` and applies these in the order
`_PATCHES` lists them (`patch -p1 -s -F0`: a patch whose context no longer matches fails the build). The submodule
stays at its pin; a patch goes upstream as it is once stable.

- `0001-host-classifier.patch`: `tinylid_predict_with` / `Model::predict_with` / `HostClassifier`. The log-mel tinylid
  computes is offered to a host classifier first (the app's GPU, `ChatInputDictationGPU`'s `TinyLIDGPUClassifier`); a
  refusal classifies it on the CPU. `predict` and `tinylid_predict` are unchanged.

## Changing a patch

1. Copy the submodule's `src/` and `include/` into two folders, `a/` and `b/`, and apply the patches before yours to both
   (`patch -p1 -d b < …`).
2. Edit `b/`.
3. `diff -ru a b`, from the folder holding both, is the new patch (paths `a/src/lib.rs`, `b/src/lib.rs`: `-p1`). Keep
   its first line, the description.
4. Build `//third-party/tinylid:tinylid_archive` and count the C functions:
   `nm --no-llvm-bc -gU bazel-bin/third-party/tinylid/libtinylid.a | grep ' T _tinylid_' | sort -u | wc -l` gives 8
   (`tinylid_alloc` / `tinylid_dealloc` are wasm-only).

# MetalEngine — agent notes

## Keep a subject layer at one size; scale it as a layer

**Resizing a `MetalEngineSubjectLayer` is expensive** (the user, 2026-11-18). A render spec whose size differs from
the layer's current allocation:
- frees that allocation, two slots in a shared surface (`scheduledClearAllocations`, `refreshLayerAllocation`);
- searches the shared 2048 × 2048 atlases for room for a new one, or creates a new `IOSurface` (`addSurface`);
- swaps the layer's `contents` and `contentsRect`.

A dedicated surface (`prefersDedicatedSurface`) resizes inside itself only while the new size fits.

So a subject whose size changes over time (a growing blob, a shrinking or springing drop) keeps one render size for its
life and changes its on-screen size through the layer's `transform` (a scale), which costs the render server nothing
and can be keyframed. Sizing the layer per frame (or in steps as its content grows, as the profile's gift drops once
did) reallocates on every step.

## `MetalPipelineCacheTests`

`//submodules/MetalEngine:MetalPipelineCacheTests` is a host `swift_test`
(`./build-input/bazel-9.2.0-darwin-arm64 test //submodules/MetalEngine:MetalPipelineCacheTests`; one test via
`--test_filter=MetalPipelineCacheTests/<name>`, comma lists are not supported). It compiles only
`MetalPipelineCache.swift` + `MetalBinaryArchiveSerialization.swift` and runs on the Mac's GPU, because the simulator
has no binary archives (serializing fails an assertion there).

It pins an **Apple bug** (iOS 26.3, macOS 27): a `MTLBinaryArchive.serialize(to:)` whose final file move fails does not
throw — Metal frees the error on the compiler's reply thread and the caller crashes retaining it.
`MetalBinaryArchiveSerialization` hooks that one `NSFileManager` call to keep the error alive; the target sets
`NSZombieEnabled` so a regression fails deterministically.

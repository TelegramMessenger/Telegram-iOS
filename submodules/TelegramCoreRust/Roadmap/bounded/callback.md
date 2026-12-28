# Callback completion isolation

The [prior isolation run](../isolation/README.md) recorded a timeout at `cbOk` in `z4_engine_misc::polls_callback_password_and_misc_edges`. The linked exchange failed before Rust received a complete observation. That result does not locate the stall within the callback.

The Swift fixture holds each of the three scripted replies until the corresponding request has registered. It records registration, gate release, and delivery at the request completion boundary. The callback subscriber records its next or error event. The invalid and valid callback calls each retain one 20-second deadline across their waits. A deadline diagnostic contains only phase labels and event names.

[The supplemental Rust module](callback.rs) includes the original fixture and adds a callback-only case. The new case checks the complete event order, both callback outcomes, and the request counts. The callback RPC arrays preserve their counts with null entries so the observation contains no callback request bytes.

The controlled callback passed both final launches and rejected four modified observations. The original mixed case passed all three focused launches. The previous full-run timeout remains unexplained. See the [results](README.md).

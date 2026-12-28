# Boolean review calibration failures

These observations predate the final source lock. None earns passing credit.

1. The first focused run passed 119 of 120 tests. The busy probe produced two code 5 diagnostics with a retry message between them. The provisional Rust model expected one. The production `tryStep` path in `SqliteValueBox.swift` retries busy once. Rust now requires the exact sequence and a separate single code 11 observation for corruption. The test harness never retries the test.
2. The first wrong-output pass rejected 60 of 62 changes. P2MB24 accepted the string `success` where the file-map failure was required. Rust now requires `generic`. P2MB46 and P2MB58 also require the reported copy error domain and code.
3. In that same pass P2MB44 stopped in a Swift assertion at `SqliteValueBox.swift:40` before the proxy could inject a change. The storage objects initialize asynchronously. The fixture now observes both queues before the scan and waits for the reset log event instead of polling. The assertion's cause is unconfirmed. Independent concurrent checks are recorded separately from the original failure.
4. An exploratory conformance run used the earlier expectations for P2MB24, P2MB46 and P2MB58. Its comparison against the subsequently updated catalog correctly rejected those three traces. Only the run that used the final lock throughout is used for final trace evidence.

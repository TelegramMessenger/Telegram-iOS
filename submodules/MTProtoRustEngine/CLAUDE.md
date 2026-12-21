# Rust MTProto engine on iOS

The only transport is `third-party/mtproto-engine`. Applications and extensions supply
`RustNetworkEngineFactory` when creating a network. TelegramCore's Swift `MTContext` owns the datacenter
address book, clock offset, keys, salts and authorization tokens. `Primitives` preserves the Objective-C archive
classes, proxy model and portable crypto. Keep the keyed archive class names and selector layout stable.
Run `NetworkPersistenceTests` after changing the storage layer.
Wrapper internals and open items: `third-party/mtproto-engine/docs/swift-integration.md`.

Load-bearing, and none of it shows up as a build error:

- **No `-Clto` on the engine's Bazel targets.** Every `rust_static_library` in the app (also wallet-engine and tlottie)
  shares ONE std: the archives embed identical std members and ld64 pulls a member only for an undefined symbol. LTO
  internalizes std into the archive and duplicates it.
- **Hardware crypto is re-applied by hand** in `MODULE.bazel`, because Bazel reads neither `.cargo/config.toml` nor
  target-specific Cargo features: `--cfg aes_armv8` is a `crate.annotation` on `aes`, and sha2's `asm` is in the spec.
  Without them crypto silently runs ~15x slower. The crates holding non-generic hot code (`aes`, `sha1`, `sha2`,
  `flate2`, `miniz_oxide`, `adler2`, `simd-adler32`, `crc32fast`, `num-bigint`, `num-integer`) also carry
  `-Copt-level=3` annotations: rules_rust otherwise builds them at opt-level 0 under `--configuration=debug_*`.
  `third-party/mtproto-engine/scripts/verify-ios-link.sh <unstripped binary>` checks both crypto settings and the
  single std.
- **Repin only the engine's crates:** `CARGO_BAZEL_REPIN=1 CARGO_BAZEL_REPIN_ONLY=mtproto_engine_crates`. A bare
  `CARGO_BAZEL_REPIN=1` also re-resolves the wallet's loosely pinned crates.
- `third-party/mtproto-engine/.gitignore` ignores `/build/`, not `/build`: on a case-insensitive file system the bare
  pattern also ignores the Bazel `BUILD` file, which then exists only locally.
- A main-session `401` logs out
  (`rustEngineAuthorizationRequiredAction`), except `SIM_BIND_REQUIRED`, a frozen session (SIM binding), which is an
  ordinary error (`submodules/TelegramCore/Sources/Network/CLAUDE.md`, "A frozen session"). **Never gate it on `MTContext.checkIfLoggedOut`**: the `401` is already
  the server's verdict, while the probe is a key exchange and bind that can only say less. The probe must contact the
  server: its auth action carries `replacesExistingKey` and `probedPermanentKey`, so it always makes a fresh temporary
  key, binds it to the probed permanent key, never stores it and gives up without a verdict after 120 s. Without them
  it completes on the stored `EphemeralMain` key (the main session's own, or a stale copy of an expired engine key) and
  never logs anyone out.
- **Refused binds alone never log out.** A server refuses fresh temporary keys for a while for other reasons too, and a
  logout wipes local data. The engine's `PermanentKeyInvalid` on the home datacenter (`handlePermanentKeyInvalid`) is
  made of refused binds only:
  - The registry starts a check only with the active context's Rust factories. Factory installation,
    removal and the decision to start a probe are serialized on the context queue.
    The engine's check logs out only when all of these hold (`rustEnginePermanentKeyUnknownDenial`):
    - the context registry has the engine's report and a session's refused bind, watched for 10 s;
    - the server has shown no sign of knowing the key in this context within the last day (an answer, an update or an
      accepted bind under it). This is tdlib's immunity: a datacenter incident can hide a known key, -404s included;
    - after that, a call sent under the permanent key itself (`help.test`, no PFS, as tdlib validates its main key)
      gets nothing but `AuthKeyInvalid` (`-404` twice, the second on a fresh connection), and the evidence still holds.

    Any answer to that call, an error included, keeps the account, and no answer gives no verdict.

  A false logout is the worst outcome there is: never loosen any of these.
- `RustEngineActions` makes permanent keys and transfers authorization over the same engine as normal requests.
  The context keeps a permanent key that appeared while the action ran. A failed transfer exports fresh bytes
  on retry and checks that the destination key still matches before writing the token. Before login a confirmed
  unknown home key is replaced through `Network.permanentKeyUnknown`.
- **`MTEventKindUpdatesReset` names the requests a session change leaves pending** (`MTUpdatesResetPending`, the
  engine ids as little-endian `u64`s in the payload; `RpcEvent::UpdatesReset { pending }`): for `ServerSessionReset`
  and `LocalSessionReset`, every request the RPC client still holds, binds excluded (they are not in its table); none
  for `updatesTooLong` and lost updates. An answer the notice's own packet carries to a send the notice invalidated
  (below its first valid message) completes the request (S16) but takes it off that reset's list
  (`SessionEvent::Result.invalidated`): it may have been computed before the old session was lost. `RustNetworkSession` maps them through `pendingById` to the requests'
  `NetworkRequestId`s for the sink (`rustEngineUpdatesResetPendingIds`; `submodules/TelegramCore/Sources/Network/CLAUDE.md`,
  "Request ids and session resets").
- **The launch gate** (launch sync time, Part 3; the owner: "getDifference should be sent as the first and only
  request on launch, and the answer should come in one roundtrip, provably"). `RustNetworkSession.awaitLaunchLead`
  calls `mt_session_await_lead` on the session's queue, before any request; a request with `isLaunchLead` carries
  `MTRequestFlagLead`. In the engine (`mtproto-core`'s `Session`, beside the bind gate) only the bind and the lead go
  until the lead's round ends (its result or an error the host sees, or a cancel; never an error the RPC layer resends at
  once, nor a salt, time, key or connection resend), 10 s after it first went out, or 5 s after the await with no lead.
  The rule is TelegramCore's `SyncCore/Model/LaunchGate.lean` with four theorems, checked on every packet by the
  engine's seeded `rpc/launch_gate_tests.rs` and on real sockets by its explorer (`LeadInterfered`); the engine logs
  `launch gate opened: …`, `salt corrected`, `time corrected`. Don't send anything on a lead-awaiting session that must
  bypass it: there is no bypass.
- `Network.isUserOnline` (from `Account.shouldKeepOnlinePresence`, wired on iOS only) reaches every session through
  `NetworkEngineSession.setOnline`; the Rust engine then uses tdlib's online keepalive timing. macOS, where Rust is the
  default, stays offline-timed until that cadence is measured there.

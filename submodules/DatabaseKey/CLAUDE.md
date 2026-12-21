# DatabaseKey — agent notes

The database key, where it lives, how every process finds it, the main app's move between the file and the keychain,
and the sealing of the login keys kept outside the databases. Design:
`docs/superpowers/specs/2026-12-17-database-key-keychain-design.md`; plan:
`docs/superpowers/plans/2026-12-18-database-key-keychain.md`. **A lost key is a lost database**: an owner deletes a
database it cannot open, and once the backup copy of the login keys is sealed with the same key, the login goes too.

## Where the key lives

48 bytes: a 32-byte SQLCipher key, then a 16-byte salt (`ValueBoxEncryptionParameters.Key`, `.Salt`). It is in one of
two places, or in both:

- **The keychain item**: a generic password with service `org.telegram.database-key.v1` and account `database-key`, in
  the access group `group.<baseAppBundleId>`. That is PasscodeCore's `sharedAccessGroup()`, which the app and all five
  extensions share. It is `kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly` and not synchronizable, so it never
  travels in a backup. `SystemDatabaseKeychain` is compiled but not unit-tested, because it needs the app's entitlements.
  Only a device proves the access group; the simulator does not.
- **`<rootPath>/.tempkey`** (`telegram-data/` in the app group): today's file, and what the kill switch writes back.
  Every file operation runs under `flock` on `.tempkey.lock`. The lock is tried 100 times, 20 ms apart; after that the
  process goes on without it and logs `DatabaseKey: proceeding without the key lock`.

Every process resolves the key with `resolveDatabaseKey(rootPath:baseAppBundleId:isMainApp:log:)`; BuildConfig's
function is gone. `isMainApp` is true in AppDelegate only, false in all five extensions. A 48-byte file wins. A 32-byte
file is upgraded by adding a salt, then written and read back. Otherwise the keychain decides, and `errSecItemNotFound`
creates 48 random bytes, under the creation rule below. If `SecItemAdd` answers duplicate, another process won the
race, and its item is read.

**Who may create.** Any process may create while no encrypted account database exists: that is a fresh install, whose
processes race, and the race is why creating is not the main app's alone. Only the main app encrypts, and always with a
key it found, so a not-found beside an encrypted database is a wrong answer or a lost key. A new key there would become
every process's key: the main app's next launch would delete the database it cannot open, and the login sealed with
the lost key would go with it. So, beside one:

- an extension creates nothing and gets `.unavailable("no keychain item beside an encrypted account database")`;
- the main app reads the keychain once more. A 48-byte item is used, and a failed read is "no key". Only a second
  not-found creates, as before, followed by the lost-key line below: a truly lost key must still let the app start.

A database counts when bytes `72..<92` of `account-*/postbox/db/db_sqlite` are not all zero (see below). So does a
`db_sqlite` that exists but cannot be read, and a root that exists but cannot be listed: either may hold one. A missing
root, account directory or file counts as none. The check (`accountDatabasesANewKeyWouldLose`) runs only on a
not-found, never on the path that finds a key.

**Never create a key when a read fails.** Each of these is "no key", never a new one:

- a keychain read that fails with anything but `errSecItemNotFound`, such as before the first unlock, in a prewarm, or
  on an entitlement problem;
- a `.tempkey` that cannot be read for any reason but `ENOENT`;
- a 32-byte upgrade that cannot write its file and read it back;
- a keychain item that is not 48 bytes.

On "no key" the main app logs and then `preconditionFailure`s, and the extensions take their existing early exit. Siri's
process outlives a request: it keeps a resolved key for its life but never a failure, so the next request resolves again
(`extensionEnvironment()` in `IntentHandler.swift`). The simulator enforces neither data protection nor keychain
accessibility, so the host tests are the only evidence for these rules.

When the main app creates a key beside an encrypted account database, it logs the lost-key line once per database:
`DatabaseKey: created a new key while an encrypted account database exists at <path>; its data is lost`. An unreadable
database's path carries `(unreadable, errno N)`. "Encrypted" means that bytes `72..<92` of
`account-*/postbox/db/db_sqlite` are not all zero. SQLCipher keeps the 32-byte plaintext header, so the SQLite magic
alone says nothing.

## The move (main app only)

`DatabaseKeyMigration` (TelegramUI) runs `performDatabaseKeyMove` on its own serial queue, under the key's lock, and
logs every step. The steps come from `databaseKeyMove(file:keychain:killSwitch:)`:

| `.tempkey` (48 bytes) | keychain | switch | steps |
| --- | --- | --- | --- |
| `b` | missing, or other bytes | off | seal the login keys, store `b` in the keychain, delete the file |
| `b` | `b` | off | none: **the file is kept** |
| absent | `k` | off | seal the login keys (a copy still plain) |
| `b` | `b` | on | unseal the login keys |
| `b` | missing, or other bytes | on | store `b` in the keychain, unseal the login keys |
| absent | `k` | on | write `k` to the file, unseal the login keys |

There are no steps in three cases: the file or the keychain cannot be read, the item is not 48 bytes, or there is no
key at all. A file of any other length counts as absent.

**Only the key this launch used moves.** `DatabaseKeyMigration` passes `performDatabaseKeyMove` the 48 bytes AppDelegate
resolved (`resolvedKey`, from `SharedAccountContextImpl`'s `encryptionParameters`). Under the lock, the move compares
them with the key it finds: the file's bytes when it has 48, otherwise the keychain's. On a difference it does nothing
and logs `… is not the key this launch resolved; nothing moves`. That happens when a 32-byte upgrade races past the
lock's timeout and another process writes a different salt. Without the check, the move would store and delete that
other key while the databases and the sealed login keys use this launch's key, and the next launch would be a logout.

- **Order.** The steps run in order and the move stops at the first one that fails. Storing in the keychain means an
  add, or an update on duplicate, followed by a read-back that must give the same bytes. The file is deleted only after
  the same move has read its bytes back from the keychain. The seal comes before the store, which is a departure from
  the spec. A crash between those two steps is row 1 again at the next launch. A crash between the store and the
  delete is row 2. `testACrashAtEveryStepOfTheMoveLeavesEveryLoginKeyReadable` pins both.
- **Why a kept file stays.** A file that matches the keychain is there for one of two reasons: the kill switch wrote it
  back earlier in this release, or a crash came between the store and the delete. Every process reads the file first,
  and the keychain holds the same bytes, so the two copies cannot disagree. Turning the switch off again does not move
  the key back into the keychain. What a later release does with a kept file is that release's decision.
- **Older builds.** An older build installed without the switch on finds no `.tempkey`, creates a new key, and deletes
  the encrypted databases. That is a logout, and it is accepted. With the switch on, the file is back and older builds
  open the databases.
- **When it runs.**
  - Trigger 1, once per launch (`SharedAccountContextImpl`), as soon as every record that is not logged out has a
    context. It is checked on every pass of the accounts handler after the first publication, so it can run on a pass
    that publishes nothing: one that only removes a record which opened unauthorized, or a duplicate. The kill switch
    then comes from each context's current configuration (the stored one, or a newer one already delivered).
  - Trigger 2 (`AccountContextImpl`'s configuration handler) runs it with the switch on whenever an account's
    configuration arrives with it, so that `.tempkey` is written at once. It is on-only, and it runs only after trigger
    1 has run (`didRunDatabaseKeyMigration`, main queue), so nothing moves before every account has opened. A
    configuration delivered earlier is not lost: trigger 1 reads it.
  - Extensions never move anything.
  - Each run also deletes `account-*/notificationsKey`, a plaintext copy of the notification key that nothing on iOS
    reads; it is written on macOS only.

## The kill switch

The kill switch is `ios_killswitch_database_key_keychain` in the app configuration. Any value turns it on, in any
account that is not on the test servers (`databaseKeyKillSwitchIsOn`). In debug builds, `TG_DATABASE_KEY_KILLSWITCH=1`
in the launch environment also turns it on. When on, it writes `.tempkey` from the keychain and the login keys back in
plaintext. It does **not** stop encryption, because the main app's own opens encrypt the account databases before any
configuration is read.

## Sealed login keys

A sealed value is `"TGLK"` followed by `0x01`, then `AES.GCM.SealedBox.combined`: a 12-byte nonce, the ciphertext and
a 16-byte tag. Every seal uses a fresh nonce. Its key is
`HKDF<SHA256>.deriveKey(inputKeyMaterial: key32, salt: salt16, info: "org.telegram.login-keys.v1", outputByteCount: 32)`
(`LoginKeySealer`).

- **What is sealed.**
  - The secret bytes of each record's backup copy (`AccountBackupData` in `accounts-metadata/atomic-state`). The ids
    stay readable, because the notification extension finds a push's account by the notification key's id before it
    opens anything.
  - The whole of `accounts-metadata/login-tokens`.
- **TelegramCore's side.** TelegramCore sees only the `LoginKeyCipher` closures and imports no CryptoKit. Every process
  reads both forms. A sealed copy that does not open reads as absent and is written back byte for byte, never as
  `null`.
- **The form of new writes.** A process seals what it writes when it resolved its key from the keychain
  (`sealsLoginKeys`). `AccountManager.setLoginKeysSealed` switches the form and rewrites the copies.
- **Out of scope.** `storeFutureLoginToken` (`TelegramCore/Sources/Authorization.swift`) keeps a plaintext base64 copy
  of the login tokens in the iCloud key-value store under `T_SLTokens`. The accounts database (`accounts-metadata/db`)
  is not encrypted either.

## Tests

Host `swift_test`, with the rules, the store, the sealer and the move run against a fake keychain:

`./build-input/bazel-9.2.0-darwin-arm64 test //submodules/DatabaseKey:DatabaseKeyTests --test_output=errors`

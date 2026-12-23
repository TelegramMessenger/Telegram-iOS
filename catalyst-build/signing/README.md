# Signing a local Mac Catalyst development build

Use a bundle ID registered to your Apple developer team in the Telegram build configuration.
Enable the App Groups capability for `group.<bundle-id>`. In Xcode, enable automatic signing on a Mac Catalyst target with this bundle ID and group, select your team and your Mac as the destination, and build once to create the Mac Catalyst development provisioning profile. Xcode needs an Apple Development certificate and its private key in the login keychain.

After linking, run this command from the repository root.

```sh
python3 catalyst-build/tools/assemble-app.py
```

Assembly selects a Mac Catalyst profile that covers the configured identifier and groups and matches an available signing identity. It expands the entitlement template using this profile's team and app identifier prefix, embeds the profile, signs the bundle, and runs `codesign --verify --strict --deep`. Use `--profile /path/to/application.provisionprofile` to select a specific profile. The resulting development build runs on Macs included in the profile.

For compilation and resource checks, pass `--no-sign`. Add `--classic-icon` if the build host cannot render Icon Composer documents. It uses the repository's 1024-pixel Telegram icon and compiles the catalog with Apple's asset compiler.

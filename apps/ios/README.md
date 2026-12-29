# Maimoni for iOS

Run the native tasks from the repository root on macOS with Xcode installed.

- `mise run ios:build` produces an unsigned release for iPhone.
- `mise run ios:run` launches debug in the iPhone simulator. Pass a simulator UDID to select one.
- `mise run ios:preview` resets a separate simulator app to a sample local budget for the current month. Opening it from its icon keeps your edits.
- `mise run ios:test` runs the Swift core tests. `mise run ios:check` builds the app and runs those tests.
- `mise run ios:install <device-udid>` signs the release and installs it on an iPhone. It requires a development team configured in Xcode.
- `mise run ios:archive <export-options.plist>` archives and exports an IPA. Set `VERSION` and `CODE` to override the local defaults. Signing tasks use `ios:keychain` to unlock the optional SSH build keychain.
- `mise run ios:branding` resizes the 1024px App Store icon for the other entries in the asset catalog.

Run `mise run android:release ::: ios:build` to build both native releases on macOS.

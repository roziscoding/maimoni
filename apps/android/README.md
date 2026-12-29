# Maimoni for Android

The Android app uses Kotlin and Jetpack Compose. Run these tasks from the repository root.

- `mise run android:build` builds the debug APK with package name `ninja.roz.maimoni.poc`.
- `mise run android:run` installs and launches debug on an existing emulator, or boots the AVD named by `ANDROID_AVD` (default `maimoni`). Pass a serial to select a connected device.
- `mise run android:preview` uses a separate `.preview` package and reloads a sample local budget on startup. It needs no backend.
- `mise run android:install` installs a signed release using `key.properties`. Pass the device serial when more than one is connected.
- `mise run android:branding` regenerates the adaptive launcher icons on macOS from the xxxhdpi foreground.
- `mise run android:test` runs the JVM tests.
- After `mise run install`, use `mise run android:integration` to test account and sync flows against a temporary in-memory backend.
- `mise run android:check` builds debug and runs both test suites.
- `mise run android:backend` serves the same kind of isolated backend for the emulator at `10.0.2.2:3001`. Data lasts until the process exits.
- `mise run android:release` builds the release APK in `apps/android/app/build/outputs/apk/release/`. Local builds are unsigned unless `apps/android/key.properties` supplies the keystore.

## Updates

The Android release workflow promotes main to beta and beta to stable. The first native release is 1.0.0. The workflow passes the version and build number to Gradle and publishes the signed APK under the existing `mobile-v` tag prefix.

Updates keep the package name `ninja.roz.maimoni` and the original signing key. The app imports data from previous Flutter installations. Gradle verifies and extracts the Android storage library used to read existing credentials. Building requires no Flutter SDK.

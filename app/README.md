# uavrt_field_review

A new Flutter project.

## Getting Started

This project is a starting point for a Flutter application.

A few resources to get you started if this is your first Flutter project:

- [Learn Flutter](https://docs.flutter.dev/get-started/learn-flutter)
- [Write your first Flutter app](https://docs.flutter.dev/get-started/codelab)
- [Flutter learning resources](https://docs.flutter.dev/reference/learning-resources)

For help getting started with Flutter development, view the
[online documentation](https://docs.flutter.dev/), which offers tutorials,
samples, guidance on mobile development, and a full API reference.

## Building

Map keys: pass both key files from the hub's `PRIVATE/keys/` with
`--dart-define-from-file` (never commit them).

Android release signing: release APKs are signed with the app's own key,
`PRIVATE/keys/uavrt_field_review_release.jks`, described by
`PRIVATE/keys/uavrt_field_review_key.properties` (both in the hub, git-ignored,
never in this repository). `android/app/build.gradle.kts` finds the properties
file through `UAVRT_FIELD_REVIEW_KEY_PROPERTIES` (environment variable or
Gradle property, an absolute path) or at `<hub>/PRIVATE/keys/`. Without it a
release build is signed with the debug key and Gradle warns; such an APK cannot
update an install signed with the release key. Keep a backup of both files:
without them, a future build cannot update the installed app.

    flutter build apk --release \
      --dart-define-from-file=<hub>/PRIVATE/keys/esri_key-uavrt_postflight.json \
      --dart-define-from-file=<hub>/PRIVATE/keys/maptiler_key-uavrt_postflight.json

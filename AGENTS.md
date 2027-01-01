# Repository Guidelines

## Project Structure

AIdea is a cross-platform Flutter client for AI chat and image generation. The Dart package is named `askaide`. The `main` branch is the V3 development line. The backend lives in the separate `mylxsw/aidea-server` repository.

- `lib/main.dart` initializes the app and registers routes. Put screens and reusable UI in `lib/page/` and `lib/page/component/`.
- `lib/bloc/` handles state and events. `lib/repo/` contains repositories, API clients, and models. SQLite migrations live in `lib/data/migrate.dart`, and translations live in `lib/lang/`.
- Register bundled files from `assets/` in `pubspec.yaml`. Keep platform runner changes in the corresponding `android/`, `ios/`, `linux/`, `macos/`, `web/`, or `windows/` directory.

## Build and Development

- `flutter pub get` installs dependencies. `flutter run -d <device-id>` launches a debug build, and `make run` launches a release build.
- `make build-macos-debug` builds the macOS Debug app with BuildBerth when available. See [local build and signing options](docs/macos-signing.md#本地-debug-验编).
- `flutter analyze` checks Dart code with the rules in `analysis_options.yaml`.
- `make build-android` produces a release APK. `make build-web` produces a release web bundle and uses Go to post-process `build/web/main.dart.js`. Use `make build-web-samehost` when the web app and API share an origin.

## Coding Style

Use two-space indentation and run `dart format` on changed Dart files. Use `lower_snake_case.dart` for filenames, `UpperCamelCase` for types, and `lowerCamelCase` for members. Follow the existing BLoC file pattern, such as `account_bloc.dart`, `account_event.dart`, and `account_state.dart`.

## Testing

The repository currently has no Flutter test suite or coverage threshold. Place new unit and widget tests under `test/`, name them `*_test.dart`, and run them with `flutter test`. Smoke-test the affected flow on a relevant device or browser and record the platform and result in the PR.

## Commits and Pull Requests

Git history uses short, plain-language subjects. Prefer specific summaries such as `Fix verification code line breaks`. In the PR, explain the change, link any related issue, list the checks you ran, and include screenshots for visible UI changes.

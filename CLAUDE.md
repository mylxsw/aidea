# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Project status

AIdea is a Flutter client (package name `askaide`, imports are `package:askaide/...`) for multi-model AI chat and image generation. `main` is the in-development **V3** line, but the code currently still reflects the V2 client (`pubspec.yaml` is `2.0.0+1`). V2 and V1 live on the `v2.x` / `v1.x` branches. The backend is a separate repo (`mylxsw/aidea-server`, Go); this repo is client only.

## Commands

There is no `test/` directory and no test suite. Lint config is `flutter_lints` (`analysis_options.yaml`).

```bash
flutter pub get
flutter analyze
flutter run                      # or `make run` (release mode)
flutter build apk --release --no-tree-shake-icons   # make build-android
flutter build web --web-renderer canvaskit --release # make build-web
```

- Always pass `--no-tree-shake-icons` for release builds (the Makefile does).
- `make build-web` also runs `scripts/main.go` (Go) to post-process `build/web/main.dart.js`; `build-web-samehost` passes `--dart-define=API_SERVER_URL=/` for serving the web app on the same host as the API.
- Other Makefile targets (`build-macos`, `build-dmg`, `ipa`, `build-appimage`, `deploy-web`) contain the maintainer's personal signing identity, paths and hosts — don't run them as-is.
- CI (`.github/workflows/build_windows_app.yml`) only builds the Windows MSIX, pinned to Flutter 3.19.2. Dart SDK constraint is `>=3.0.0 <4.0.0`.
- Backend URL: `lib/helper/env.dart` — default `https://ai-api.aicode.cc`, override with `--dart-define=API_SERVER_URL=...`.
- When cutting a release, bump the version in both `pubspec.yaml` and `clientVersion` in `lib/helper/constant.dart`.

## Architecture

Layered under `lib/`: `page/` (UI) → `bloc/` (state) → `repo/` (data) → server API / local SQLite.

- **`lib/main.dart`** is the composition root and is large. It opens the sqflite DB (with `data/migrate.dart` for schema upgrades; `sqflite_common_ffi` / `_web` on desktop/web), builds the repositories, initialises singletons (`ModelResolver`, `APIServer`, `ModelAggregate`, `Cache`, `Ability`), fetches the server's capability manifest (falling back to hard-coded defaults if it fails), then runs the app. **All routes are declared here** with `go_router`; new pages must be registered in this file.
- **`lib/repo/`**: `*_repo.dart` files wrap local data providers (SQLite: settings, rooms, chat messages, cache, creative-island history) and direct provider clients (OpenAI, DeepAI, StabilityAI). `repo/api/` holds the HTTP clients for the AIdea server (user, quota, payment, models, creative, admin, …) and `api_server.dart` is the `APIServer` singleton facade. `repo/model/` are plain data classes.
- **`lib/bloc/`**: `flutter_bloc` blocs, each as a `*_bloc.dart` / `*_event.dart` / `*_state.dart` triple. Chat is special: `ChatBlocManager` (`bloc_manager.dart`) keeps one `ChatMessageBloc` per room/history id, created via the factory passed in `main.dart`.
- **`lib/helper/`**: cross-cutting singletons and utilities. `ModelResolver` routes a chat/image request to the right backend based on model type; `Ability` exposes server-driven feature flags (payment methods, home models, websocket support) from the capability manifest; `platform.dart` has `PlatformTool.isDesktop()` etc. for per-platform branching.
- **`lib/page/`**: screens grouped by feature (`chat`, `creative_island`, `balance`, `setting`, `admin`, `lab`, `auth`); shared widgets and theming are in `page/component/` (`theme/` for sizing/colours).
- **`lib/lang/lang.dart`**: the `AppLocale` mixin holds string-key constants plus the per-language maps (registered via `MapLocale` in `main.dart`). UI text is looked up with `AppLocale.xxx.getString(context)`; add new keys and translations here.

Platform folders (`android/ ios/ macos/ linux/ windows/ web/`) are standard Flutter runners plus packaging assets (`install.iss`, `build-win*.bat`, `AppRun`, `askaide.desktop`, `nginx.conf`, `Dockerfile` for the web build).

Code comments and many strings are in Chinese.

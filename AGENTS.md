# Chuck Interceptor — guide for AI agents working on this repo

Flutter package: in-app HTTP inspector. Captures traffic from Dio, `dart:io` `HttpClient` and any
other client (generic adapter), and shows it in a debug UI.
To *use* the package in an app, read [llms.txt](llms.txt) instead.

## Commands

```bash
flutter pub get
flutter analyze
flutter test                      # core logic tests in test/
cd example && flutter run         # demo app
flutter pub publish --dry-run     # before a release
```

## Architecture

- `lib/chuck_interceptor.dart`: public facade `Chuck` + exports. Only what is exported here is public API.
- `lib/src/core/chuck_core.dart`: `ChuckCore`, state holder. `BehaviorSubject<List<ChuckHttpCall>>` (RxDart),
  FIFO limit (`maxCallsCount`), navigation to the inspector, shake detection, file saving.
- Adapters turn client-specific data into `ChuckHttpCall`:
  - `chuck_dio_interceptor.dart`: Dio `InterceptorsWrapper`
  - `chuck_http_client_adapter.dart` / `chuck_http_client_extensions.dart`: `dart:io` `HttpClient`
  - `chuck_generic_adapter.dart`: plain values (method, uri, headers, body, status). Generated ids count down from `-1`
    so they never collide with `hashCode` ids.
- `lib/src/model/`: data classes (`ChuckHttpCall`, `ChuckHttpRequest`, `ChuckHttpResponse`, `ChuckHttpError`, ...).
  Request/response/error are nullable.
- `lib/src/ui/page/`: list (search, sort), details (tabs), stats. `lib/src/ui/widget/`: reusable widgets, including
  `ChuckButton` (floating draggable bubble, shown via `MaterialApp.builder` = `chuck.builder`).
- `lib/src/theme/`: `ChuckThemeExtension` (a `ThemeExtension`).
- `lib/src/helper/`, `lib/src/utils/`: alerts, copy, save, parser, constants, `ShakeDetector`.

## Flow

1. Adapter creates a `ChuckHttpCall(id)` (Dio/HttpClient: `hashCode` of the request object) and adds it to `ChuckCore`.
2. Response / error is matched by id with `_selectCall(id)` (returns null when missing, never throws).
3. UI listens to `callsSubject`; list copies are always new instances so the subject emits.
4. Over `maxCallsCount`, the oldest call (by `createdTime`) is replaced.
5. When `enabled` is false every entry point returns immediately (`-1` for generated ids).

## Conventions

- Keep dependencies minimal: `flutter`, `material_ui`, `path_provider`, `dio`, `rxdart`. Do not add share,
  package-info, notification or HTTP-client packages; expose a callback or plain-value API instead
  (see `onShare`, `packageInfoProvider`, generic adapter).
- Interceptors must never break the host app: wrap work in try/catch, log with `ChuckUtils.log()`, degrade gracefully.
- Respect `maxBodySize`; never store unbounded bodies.
- Immutable list copies for stream updates; dispose streams and subscriptions in `dispose()`.
- Public API change → update `README.md`, `llms.txt`, `CHANGELOG.md` and the `Chuck` doc comments together.
- UI tests are avoided (navigator dependencies). Add unit tests to `test/` for core logic: add/remove, FIFO,
  correlation, cURL generation, generic adapter.

## Release checklist

1. Bump `version` in `pubspec.yaml`; add a section to the top of `CHANGELOG.md`.
2. Update README/llms.txt if the API changed.
3. `flutter analyze && flutter test && flutter pub publish --dry-run`.
4. `flutter pub publish`, then tag `v<version>`.

## Gotchas

- Nothing shows up: navigator key not attached to `MaterialApp`, or `enabled: false`.
- `HttpClient` response body must be read by the caller and passed as `body:`.
- Shake detection works only on physical devices.
- `.pubignore` keeps `media/` (used by the pub.dev screenshot), and excludes `AGENTS.md`, `CLAUDE.md`, tests and example platform folders.
  `llms.txt` is published on purpose.

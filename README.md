# Chuck Interceptor

[![pub package](https://img.shields.io/pub/v/chuck_interceptor.svg)](https://pub.dev/packages/chuck_interceptor)
[![pub points](https://img.shields.io/pub/points/chuck_interceptor)](https://pub.dev/packages/chuck_interceptor/score)
[![license](https://img.shields.io/github/license/SunnatilloShavkatov/chuck_interceptor)](LICENSE)

**In-app HTTP inspector for Flutter.** See every request and response your app makes — right on the
device, without a proxy or a desktop tool. Works with Dio, `dart:io` `HttpClient` and any other client.

<p align="center">
  <img width="250" src="https://raw.githubusercontent.com/SunnatilloShavkatov/chuck_interceptor/master/media/13.jpg" alt="Chuck inspector">
</p>

Inspired by [Chuck](https://github.com/jgilfelt/chuck) and [Chucker](https://github.com/ChuckerTeam/chucker).

## Features

- Full request / response details: headers, query, body, status, duration, errors
- Floating draggable button with a live call counter (turns orange in flight, red on failure)
- Search and filter, sort, statistics screen
- Copy a call as a **cURL** command
- Save all calls to a file and share them (you pick the share plugin)
- Open the inspector by shaking the device
- Dio interceptor, `HttpClient` adapter and a client-agnostic API (`package:http`, Chopper, Retrofit, custom)
- Theming via `ChuckThemeExtension`
- Zero cost when disabled: `Chuck(enabled: false)` passes everything through
- No notification or storage permissions; no share / package-info plugin dependencies

## Install

```bash
flutter pub add chuck_interceptor
```

```dart
import 'package:chuck_interceptor/chuck_interceptor.dart';
```

## Quick start

```dart
final chuck = Chuck(enabled: kDebugMode);

// 1. Connect to your app (shows the inspector and the floating button)
MaterialApp(
  navigatorKey: chuck.navigatorKey,
  builder: chuck.builder,
  home: const HomeScreen(),
);

// 2. Connect to your HTTP client
final dio = Dio()..interceptors.add(chuck.dioInterceptor);
```

That is all. Make a request and tap the floating button.

> Using your own `GlobalKey<NavigatorState>`? Pass it: `Chuck(navigatorKey: myKey)`, or set it later with
> `chuck.setNavigatorKey(myKey)`.

## HTTP clients

### Dio

```dart
final dio = Dio();
dio.interceptors.add(chuck.dioInterceptor);
```

### HttpClient (`dart:io`)

```dart
final request = await httpClient.getUrl(Uri.parse('https://jsonplaceholder.typicode.com/posts'));
chuck.onHttpClientRequest(request);
final response = await request.close();
final body = await response.transform(utf8.decoder).join();
await chuck.onHttpClientResponse(response, request, body: body);
```

Or the shorter extension (note: it reads the whole response body for you, so the returned
`HttpClientResponse` stream is already consumed):

```dart
httpClient
    .postUrl(uri)
    .interceptWithChuck(chuck, body: body, headers: {});
```

### Any other client (`http`, Chopper, Retrofit, custom)

Chuck takes plain values, so it does not depend on those packages.

A finished call, in one step:

```dart
final response = await http.get(uri);

chuck.logHttpCall(
  method: response.request!.method,
  uri: response.request!.url,
  statusCode: response.statusCode,
  requestHeaders: response.request?.headers,
  responseHeaders: response.headers,
  responseBody: response.body,
  client: 'http package',
);
```

A streaming call, request first and result later:

```dart
final callId = chuck.logRequest(method: 'POST', uri: uri, headers: headers, body: payload);

try {
  final response = await send();
  chuck.logResponse(callId, statusCode: response.statusCode, headers: response.headers, body: response.body);
} catch (error, stackTrace) {
  chuck.logError(callId, error, stackTrace: stackTrace);
}
```

Bodies larger than `maxBodySize` are truncated. Generated ids never collide with Dio / `HttpClient` ids.

## Configuration

```dart
final chuck = Chuck(
  navigatorKey: myKey,            // optional, otherwise Chuck creates one
  enabled: kDebugMode,            // false = no overhead
  maxCallsCount: 500,             // calls kept in memory (default 1000, oldest dropped first)
  maxBodySize: 1024 * 1024,       // max stored body size in bytes (default 1 MB)
  showInspectorOnShake: true,     // physical devices only (default false)
  onShare: ...,                   // see "Saving and sharing"
  packageInfoProvider: ...,       // see "App info in exported logs"
);
```

### Floating button

`chuck.builder` is the simplest way. For full control use `ChuckButton` directly:

```dart
MaterialApp(
  navigatorKey: chuck.navigatorKey,
  builder: (context, child) => ChuckButton(
    chuckCore: chuck.core,
    visible: kDebugMode,
    alignment: Alignment.bottomLeft,
    padding: const EdgeInsets.all(24),
    draggable: true,
    hideWhenEmpty: true,
    child: child,
  ),
);
```

Prefer your own entry point? Listen to `chuck.callsStream` and call `chuck.showInspector()`:

```dart
StreamBuilder<List<ChuckHttpCall>>(
  stream: chuck.callsStream,
  builder: (context, snapshot) => Badge(
    label: Text('${snapshot.data?.length ?? 0}'),
    child: IconButton(icon: const Icon(Icons.http), onPressed: chuck.showInspector),
  ),
);
```

### Theme

```dart
MaterialApp(
  theme: ThemeData.light().copyWith(
    extensions: [ChuckThemeExtension.light.copyWith(accent: Colors.deepPurple)],
  ),
  darkTheme: ThemeData.dark().copyWith(extensions: [ChuckThemeExtension.dark]),
);
```

### Saving and sharing

Calls are saved to the app documents directory, so no storage permission is needed. Chuck has no
share dependency: pass `onShare` and forward it to the plugin you like (here `share_plus`).
Without it, the share buttons are hidden.

```dart
final chuck = Chuck(
  onShare: (content) async {
    await SharePlus.instance.share(
      ShareParams(
        subject: content.subject,
        text: content.text,
        files: content.filePath == null ? null : [XFile(content.filePath!)],
      ),
    );
  },
);
```

### App info in exported logs

Pass `packageInfoProvider` to print app name, package, version and build in the log header
(awaited once, then cached). Without it the header omits app details.

```dart
final chuck = Chuck(
  packageInfoProvider: () async {
    final info = await PackageInfo.fromPlatform();
    return ChuckPackageInfo(
      appName: info.appName,
      packageName: info.packageName,
      version: info.version,
      buildNumber: info.buildNumber,
    );
  },
);
```

## Good to know

- Keep `Chuck` disabled in release builds: `enabled: kDebugMode`.
- Requests may contain tokens and personal data. Do not ship the inspector to end users.
- Shake detection needs a physical device with an accelerometer.
- Call `chuck.dispose()` if you create Chuck more than once.

## Example

A complete runnable app is in [example/lib/main.dart](example/lib/main.dart).

```bash
cd example
flutter run
```

## For AI assistants

See [llms.txt](llms.txt) (usage) and [AGENTS.md](AGENTS.md) (working on this repo).

## Contributing

Issues and pull requests are welcome: https://github.com/SunnatilloShavkatov/chuck_interceptor/issues

## License

Apache License 2.0, see [LICENSE](LICENSE).

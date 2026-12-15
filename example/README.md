# chuck_interceptor example

Runnable demo of [chuck_interceptor](https://pub.dev/packages/chuck_interceptor).

It sends requests with Dio, `dart:io` `HttpClient` and the client-agnostic API
(`logHttpCall`, `logRequest`) to jsonplaceholder, so you can see each integration in the inspector.

```bash
flutter run
```

Tap a button to fire requests, then open the inspector with the floating button (or shake the device).
The setup itself (`Chuck(...)`, `navigatorKey`, `builder`, `dioInterceptor`) is in `lib/main.dart`.

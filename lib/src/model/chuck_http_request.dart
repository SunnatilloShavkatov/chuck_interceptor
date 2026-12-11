import 'dart:io';

import 'package:chuck_interceptor/src/model/chuck_form_data_file.dart';
import 'package:chuck_interceptor/src/model/chuck_from_data_field.dart';

class ChuckHttpRequest {
  new({
    this.size = 0,
    DateTime? time,
    Map<String, dynamic>? headers,
    this.body = '',
    this.contentType = '',
    List<Cookie>? cookies,
    Map<String, dynamic>? queryParameters,
    this.formDataFiles,
    this.formDataFields,
  }) : time = time ?? DateTime.now(),
       headers = headers ?? <String, dynamic>{},
       cookies = cookies ?? [],
       queryParameters = queryParameters ?? <String, dynamic>{};

  factory fromJson(Map<String, dynamic> json) => ChuckHttpRequest(
    size: json['size'] as int? ?? 0,
    time: DateTime.tryParse(json['time'] as String? ?? ''),
    headers: _stringKeyed(json['headers']),
    body: json['body'] ?? '',
    contentType: json['contentType'] as String?,
    cookies: _cookies(json['cookies']),
    queryParameters: _stringKeyed(json['queryParameters']),
    formDataFiles: (json['formDataFiles'] as List<dynamic>?)
        ?.map((file) => ChuckFormDataFile.fromJson(file as Map<String, dynamic>))
        .toList(),
    formDataFields: (json['formDataFields'] as List<dynamic>?)
        ?.map((field) => ChuckFormDataField.fromJson(field as Map<String, dynamic>))
        .toList(),
  );

  int size;
  DateTime time;
  Map<String, dynamic> headers;
  dynamic body;
  String? contentType;
  List<Cookie> cookies;
  Map<String, dynamic> queryParameters;
  List<ChuckFormDataFile>? formDataFiles;
  List<ChuckFormDataField>? formDataFields;

  /// Values that are not json encodable (e.g. `FormData`, bytes) are written through `toString()` by the encoder of
  /// the cache, see `ChuckCore`. Cookies are stored in their `Set-Cookie` form.
  Map<String, dynamic> toJson() => {
    'size': size,
    'time': time.toIso8601String(),
    'headers': headers,
    'body': body,
    'contentType': contentType,
    'cookies': cookies.map((cookie) => cookie.toString()).toList(),
    'queryParameters': queryParameters,
    'formDataFiles': formDataFiles?.map((file) => file.toJson()).toList(),
    'formDataFields': formDataFields?.map((field) => field.toJson()).toList(),
  };

  static Map<String, dynamic>? _stringKeyed(dynamic value) =>
      value is Map ? value.map((key, value) => MapEntry(key.toString(), value)) : null;

  static List<Cookie> _cookies(dynamic value) {
    if (value is! List) {
      return [];
    }
    final List<Cookie> cookies = [];
    for (final dynamic cookie in value) {
      try {
        cookies.add(Cookie.fromSetCookieValue(cookie.toString()));
      } on FormatException {
        // A cookie that no longer parses is dropped rather than failing the whole call.
      }
    }
    return cookies;
  }
}

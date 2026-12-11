class ChuckHttpResponse {
  new({this.status = 0, this.size = 0, DateTime? time, this.body, this.headers}) : time = time ?? DateTime.now();

  factory fromJson(Map<String, dynamic> json) {
    final dynamic headers = json['headers'];
    return ChuckHttpResponse(
      status: json['status'] as int?,
      size: json['size'] as int? ?? 0,
      time: DateTime.tryParse(json['time'] as String? ?? ''),
      body: json['body'],
      headers: headers is Map ? headers.map((key, value) => MapEntry(key.toString(), value.toString())) : null,
    );
  }

  int? status;
  int size;
  DateTime time;
  dynamic body;
  Map<String, String>? headers;

  /// Values that are not json encodable (e.g. bytes, custom objects) are written through `toString()` by the
  /// encoder of the cache, see `ChuckCore`.
  Map<String, dynamic> toJson() => {
    'status': status,
    'size': size,
    'time': time.toIso8601String(),
    'body': body,
    'headers': headers,
  };
}

class ChuckHttpError<T> {
  const new({required this.error, this.stackTrace});

  /// Restores an error persisted with [toJson]. The original error object can't be rebuilt, so it comes back as
  /// its string form, which is all the inspector shows.
  static ChuckHttpError<String?> fromJson(Map<String, dynamic> json) {
    final String? stackTrace = json['stackTrace'] as String?;
    return ChuckHttpError<String?>(
      error: json['error'] as String?,
      stackTrace: stackTrace == null ? null : StackTrace.fromString(stackTrace),
    );
  }

  final T error;
  final StackTrace? stackTrace;

  Map<String, dynamic> toJson() => {'error': error?.toString(), 'stackTrace': stackTrace?.toString()};
}

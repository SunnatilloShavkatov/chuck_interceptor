import 'dart:convert';

/// A decoded JSON Web Token (JWS compact form: `header.payload.signature`), written without a JWT package.
///
/// Decoding only: the signature is NOT verified, so the claims shown are whatever the token says. Chuck uses this to
/// display tokens it already intercepted, never to make trust decisions.
class ChuckJwt {
  const new({required this.header, required this.payload, required this.signatureLength});

  /// Decoded JOSE header, e.g. `{"alg": "HS256", "typ": "JWT"}`.
  final Map<String, dynamic> header;

  /// Decoded claims.
  final Map<String, dynamic> payload;

  /// Length of the encoded signature part; the signature itself is not kept.
  final int signatureLength;

  static final RegExp _bearer = RegExp(r'^\s*bearer\s+', caseSensitive: false);
  static final RegExp _base64Url = RegExp(r'^[A-Za-z0-9_-]+={0,2}$');

  /// Parses [token], with or without a `Bearer ` prefix. Returns `null` when it is not a decodable JWS: wrong number
  /// of parts (an encrypted JWE has five), invalid base64url, or a header/payload that is not a JSON object.
  static ChuckJwt? tryParse(String? token) {
    if (token == null) {
      return null;
    }
    final List<String> parts = token.replaceFirst(_bearer, '').trim().split('.');
    if (parts.length != 3 || parts[0].isEmpty || parts[1].isEmpty) {
      return null;
    }
    final Map<String, dynamic>? header = _decodeObject(parts[0]);
    if (header == null) {
      return null;
    }
    final Map<String, dynamic>? payload = _decodeObject(parts[1]);
    if (payload == null) {
      return null;
    }
    return ChuckJwt(header: header, payload: payload, signatureLength: parts[2].length);
  }

  /// Every header whose value is a JWT, keyed by header name, `Authorization` first.
  static Map<String, ChuckJwt> fromHeaders(Map<String, dynamic> headers) {
    final List<MapEntry<String, dynamic>> entries = headers.entries.toList()
      ..sort((a, b) => _authorizationFirst(a.key).compareTo(_authorizationFirst(b.key)));
    final Map<String, ChuckJwt> tokens = {};
    for (final MapEntry<String, dynamic> entry in entries) {
      final Object? value = entry.value;
      final String? raw = value is List ? (value.length == 1 ? value.single?.toString() : null) : value?.toString();
      final ChuckJwt? jwt = tryParse(raw);
      if (jwt != null) {
        tokens[entry.key] = jwt;
      }
    }
    return tokens;
  }

  static int _authorizationFirst(String name) => name.toLowerCase() == 'authorization' ? 0 : 1;

  /// Decodes one base64url (RFC 4648 §5, padding optional) JSON object part.
  static Map<String, dynamic>? _decodeObject(String part) {
    if (!_base64Url.hasMatch(part)) {
      return null;
    }
    final String unpadded = part.replaceAll('=', '');
    if (unpadded.length % 4 == 1) {
      return null;
    }
    final String padded = unpadded.padRight(unpadded.length + (4 - unpadded.length % 4) % 4, '=');
    try {
      final Object? json = jsonDecode(utf8.decode(base64Url.decode(padded)));
      return json is Map<String, dynamic> ? json : null;
    } on FormatException {
      return null;
    }
  }

  /// `alg` header, e.g. `HS256`, `RS256` or `none`.
  String? get algorithm => _string(header['alg']);

  /// `typ` header.
  String? get type => _string(header['typ']);

  /// `kid` header.
  String? get keyId => _string(header['kid']);

  /// `iss` claim.
  String? get issuer => _string(payload['iss']);

  /// `sub` claim.
  String? get subject => _string(payload['sub']);

  /// `aud` claim: a single string or a list of strings.
  List<String> get audience {
    final Object? aud = payload['aud'];
    if (aud is String) {
      return [aud];
    }
    if (aud is List) {
      return aud.whereType<String>().toList();
    }
    return const [];
  }

  /// `jti` claim.
  String? get id => _string(payload['jti']);

  /// `exp` claim.
  DateTime? get expiresAt => _numericDate(payload['exp']);

  /// `iat` claim.
  DateTime? get issuedAt => _numericDate(payload['iat']);

  /// `nbf` claim.
  DateTime? get notBefore => _numericDate(payload['nbf']);

  /// Whether `exp` is in the past at [now]. `false` without an `exp` claim.
  bool isExpired([DateTime? now]) {
    final DateTime? exp = expiresAt;
    return exp != null && !(now ?? DateTime.now()).isBefore(exp);
  }

  /// Time left until `exp` at [now], negative once expired. `null` without an `exp` claim.
  Duration? timeLeft([DateTime? now]) => expiresAt?.difference(now ?? DateTime.now());

  static String? _string(Object? value) => value is String ? value : null;

  /// RFC 7519 NumericDate: seconds since the epoch, possibly fractional.
  static DateTime? _numericDate(Object? value) {
    final num? seconds = value is num ? value : (value is String ? num.tryParse(value) : null);
    if (seconds == null || !seconds.isFinite) {
      return null;
    }
    // Year 0..9999, enough for any real token and inside DateTime's range.
    if (seconds < -62135596800 || seconds > 253402300799) {
      return null;
    }
    return DateTime.fromMicrosecondsSinceEpoch((seconds * Duration.microsecondsPerSecond).round(), isUtc: true);
  }
}

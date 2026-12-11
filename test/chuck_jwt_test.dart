import 'dart:convert';

import 'package:chuck_interceptor/src/utils/chuck_jwt.dart';
import 'package:flutter_test/flutter_test.dart';

String _part(Object json) => base64Url.encode(utf8.encode(jsonEncode(json))).replaceAll('=', '');

/// Builds an unsigned test token; the signature part is a placeholder.
String _token(Map<String, dynamic> payload, {Map<String, dynamic> header = const {'alg': 'HS256', 'typ': 'JWT'}}) =>
    '${_part(header)}.${_part(payload)}.c2lnbmF0dXJl';

void main() {
  group('tryParse', () {
    test('decodes header, claims and dates', () {
      final ChuckJwt jwt = ChuckJwt.tryParse(
        _token(
          {
            'sub': 'user-1',
            'iss': 'https://auth.example.com',
            'aud': ['app', 'web'],
            'jti': 'id-1',
            'iat': 1767225600,
            'nbf': 1767225600.5,
            'exp': '1767229200',
            'name': 'Тест ✓',
          },
          header: {'alg': 'RS256', 'typ': 'JWT', 'kid': 'k1'},
        ),
      )!;

      expect(jwt.algorithm, 'RS256');
      expect(jwt.type, 'JWT');
      expect(jwt.keyId, 'k1');
      expect(jwt.subject, 'user-1');
      expect(jwt.issuer, 'https://auth.example.com');
      expect(jwt.audience, ['app', 'web']);
      expect(jwt.id, 'id-1');
      expect(jwt.payload['name'], 'Тест ✓');
      expect(jwt.issuedAt, DateTime.utc(2026));
      expect(jwt.notBefore, DateTime.utc(2026, 1, 1, 0, 0, 0, 500));
      expect(jwt.expiresAt, DateTime.utc(2026, 1, 1, 1));
      expect(jwt.signatureLength, 12);
    });

    test('accepts a Bearer prefix in any case and padded parts', () {
      final String token = _token({'sub': 'a'});
      expect(ChuckJwt.tryParse('Bearer $token')!.subject, 'a');
      expect(ChuckJwt.tryParse('  bearer   $token ')!.subject, 'a');

      final String padded = base64Url.encode(utf8.encode(jsonEncode({'sub': 'abc'})));
      expect(padded, endsWith('='));
      expect(ChuckJwt.tryParse('${_part({'alg': 'none'})}.$padded.')!.subject, 'abc');
    });

    test('a single string audience becomes a list', () {
      expect(ChuckJwt.tryParse(_token({'aud': 'app'}))!.audience, ['app']);
      expect(ChuckJwt.tryParse(_token({}))!.audience, isEmpty);
    });

    test('rejects values that are not a decodable JWS', () {
      final String header = _part({'alg': 'HS256'});
      for (final String? value in [
        null,
        '',
        'Basic dXNlcjpwYXNz',
        'opaque-token',
        '$header.${_part({'a': 1})}',
        '$header.${_part({'a': 1})}.s.x.y',
        '.${_part({'a': 1})}.s',
        '$header..s',
        '$header.not+base64/.s',
        '$header.${_part([1, 2])}.s',
        '$header.${base64Url.encode(utf8.encode('not json')).replaceAll('=', '')}.s',
        '$header.A.s',
        '$header.${base64Url.encode([0xff, 0xfe]).replaceAll('=', '')}.s',
      ]) {
        expect(ChuckJwt.tryParse(value), isNull, reason: '$value');
      }
    });

    test('ignores dates that are not numeric or out of range', () {
      final ChuckJwt jwt = ChuckJwt.tryParse(_token({'exp': 'soon', 'iat': 1e20, 'nbf': true}))!;
      expect(jwt.expiresAt, isNull);
      expect(jwt.issuedAt, isNull);
      expect(jwt.notBefore, isNull);
      expect(jwt.isExpired(), isFalse);
      expect(jwt.timeLeft(), isNull);
    });
  });

  test('isExpired and timeLeft follow exp', () {
    final ChuckJwt jwt = ChuckJwt.tryParse(_token({'exp': 1767225600}))!;
    final DateTime exp = DateTime.utc(2026);

    expect(jwt.isExpired(exp.subtract(const Duration(seconds: 1))), isFalse);
    expect(jwt.isExpired(exp), isTrue);
    expect(jwt.timeLeft(exp.subtract(const Duration(minutes: 5))), const Duration(minutes: 5));
    expect(jwt.timeLeft(exp.add(const Duration(minutes: 5))), const Duration(minutes: -5));
  });

  test('fromHeaders finds every JWT header, Authorization first', () {
    final Map<String, ChuckJwt> tokens = ChuckJwt.fromHeaders({
      'X-Id-Token': _token({'sub': 'id'}),
      'Accept': 'application/json',
      'authorization': 'Bearer ${_token({'sub': 'access'})}',
      'X-List': [
        _token({'sub': 'list'}),
      ],
      'X-Many': [
        _token({'sub': 'a'}),
        _token({'sub': 'b'}),
      ],
    });

    expect(tokens.keys, ['authorization', 'X-Id-Token', 'X-List']);
    expect(tokens['authorization']!.subject, 'access');
    expect(tokens['X-List']!.subject, 'list');
  });
}

// Copyright 2026 Google LLC
//
// Licensed under the Apache License, Version 2.0 (the "License");
// you may not use this file except in compliance with the License.
// You may obtain a copy of the License at
//
//     https://www.apache.org/licenses/LICENSE-2.0
//
// Unless required by applicable law or agreed to in writing, software
// distributed under the License is distributed on an "AS IS" BASIS,
// WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
// See the License for the specific language governing permissions and
// limitations under the License.

import 'dart:convert';

import 'package:google_cloud_auth/google_cloud_auth.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:test/test.dart';
import 'package:webcrypto/webcrypto.dart';

import '../test_utils.dart';

final _jwksUri = Uri.https('example.com', '/certs');
const _issuer = 'https://issuer.example.com';
const _audience = 'my-service';
const _keyId = 'test-key-1';

final _now = DateTime.utc(2026, 6, 1, 12);

/// Where to request a GitHub Actions OIDC token, and the bearer token to use.
///
/// GitHub only sets these in jobs granted the `id-token: write` permission.
/// See https://docs.github.com/en/actions/reference/security/oidc.
final _githubTokenRequestUrl = readEnvironment('ACTIONS_ID_TOKEN_REQUEST_URL');
final _githubTokenRequestToken = readEnvironment(
  'ACTIONS_ID_TOKEN_REQUEST_TOKEN',
);

/// Converts [time] to a JWT `NumericDate`, in seconds since the epoch.
int _numericDate(DateTime time) => time.millisecondsSinceEpoch ~/ 1000;

void main() {
  late RsassaPkcs1V15PrivateKey privateKey;
  late String jwksJson;

  setUpAll(() async {
    privateKey = await testWebCryptoPrivateKey();
    jwksJson = jsonEncode({
      'keys': [
        {
          ...await (await getTestPublicKey()).exportJsonWebKey(),
          'kid': _keyId,
          'alg': 'RS256',
          'use': 'sig',
        },
      ],
    });
  });

  JwtVerifier buildVerifier({
    Set<String>? issuers = const {_issuer},
    Set<String>? audiences = const {_audience},
    Duration clockSkewTolerance = JwtVerifier.defaultClockSkewTolerance,
    DateTime? now,
    String? jwksBody,
  }) => JwtVerifier(
    jwksUri: _jwksUri,
    issuers: issuers,
    audiences: audiences,
    clockSkewTolerance: clockSkewTolerance,
    clock: () => now ?? _now,
    clientFactory: () =>
        MockClient((_) async => http.Response(jwksBody ?? jwksJson, 200)),
  );

  /// Signs a JWT with [testPrivateKey].
  ///
  /// [header] entries override the defaults, so a test can e.g. set a wrong
  /// `alg`, or drop the `kid` by setting it to `null`. [editPayloadJson] can
  /// rewrite the encoded payload, e.g. to include JSON that [jsonEncode]
  /// cannot produce.
  Future<String> mintToken({
    required Map<String, Object?> payload,
    Map<String, Object?> header = const {},
    String Function(String json)? editPayloadJson,
  }) async {
    final fullHeader = <String, Object?>{
      'alg': 'RS256',
      'typ': 'JWT',
      'kid': _keyId,
      ...header,
    }..removeWhere((_, value) => value == null);

    var payloadJson = jsonEncode(payload);
    if (editPayloadJson != null) payloadJson = editPayloadJson(payloadJson);

    final signingInput =
        '${base64UrlUnpadded(utf8.encode(jsonEncode(fullHeader)))}'
        '.'
        '${base64UrlUnpadded(utf8.encode(payloadJson))}';

    final signature = await privateKey.signBytes(ascii.encode(signingInput));

    return '$signingInput.${base64UrlUnpadded(signature)}';
  }

  /// A payload that passes every check, with the given overrides applied.
  Map<String, Object?> validPayload([
    Map<String, Object?> overrides = const {},
  ]) => {
    'iss': _issuer,
    'aud': _audience,
    'sub': 'user-123',
    'iat': _numericDate(_now.subtract(const Duration(minutes: 1))),
    'exp': _numericDate(_now.add(const Duration(hours: 1))),
    ...overrides,
  }..removeWhere((_, value) => value == #absent);

  group('JwtVerifier.verify', () {
    test('accepts a valid token and exposes its registered claims', () async {
      final token = await mintToken(payload: validPayload());

      final jwt = await buildVerifier().verify(token);

      expect(jwt.subject, 'user-123');
      expect(jwt.issuer, _issuer);
      expect(jwt.audience, [_audience]);
      expect(jwt.expiry, _now.add(const Duration(hours: 1)));
      expect(jwt.issuedAt, _now.subtract(const Duration(minutes: 1)));
    });

    test('exposes custom claims', () async {
      final token = await mintToken(
        payload: validPayload({
          'tenant': 'acme',
          'roles': ['admin'],
        }),
      );

      final jwt = await buildVerifier().verify(token);

      expect(jwt.claims['tenant'], 'acme');
      expect(jwt.claims['roles'], ['admin']);
    });

    group('malformed tokens', () {
      test('rejects a malformed JWS', () async {
        await expectLater(
          buildVerifier().verify('not-a-jws'),
          throwsA(
            isA<MalformedJwtException>().having(
              (e) => e.message,
              'message',
              contains('not a well-formed JWS'),
            ),
          ),
        );
      });

      test(
        'rejects a signed token whose payload is not a JSON object',
        () async {
          final token = await mintToken(
            payload: validPayload(),
            editPayloadJson: (_) => '"not-an-object"',
          );

          await expectLater(
            buildVerifier().verify(token),
            throwsA(
              isA<MalformedJwtClaimsException>().having(
                (e) => e.message,
                'message',
                contains('not a JWT claims set'),
              ),
            ),
          );
        },
      );
    });

    group('signature', () {
      test('rejects a token signed by a different key', () async {
        // The endpoint publishes some other key under the token's `kid`.
        final verifier = buildVerifier(
          jwksBody: jsonEncode({_keyId: testGoogleSecureTokenCertificatePem}),
        );
        final token = await mintToken(payload: validPayload());

        await expectLater(
          verifier.verify(token),
          throwsA(isA<InvalidJwtSignatureException>()),
        );
      });

      test('rejects an unknown key id', () async {
        final token = await mintToken(
          payload: validPayload(),
          header: {'kid': 'not-published'},
        );

        await expectLater(
          buildVerifier().verify(token),
          throwsA(isA<UnknownJwtKeyIdException>()),
        );
      });

      test('rejects a token with no key id', () async {
        final token = await mintToken(
          payload: validPayload(),
          header: {'kid': null},
        );

        await expectLater(
          buildVerifier().verify(token),
          throwsA(isA<UnsupportedJwtException>()),
        );
      });

      test('rejects a token with a non-string key id', () async {
        final token = await mintToken(
          payload: validPayload(),
          header: {'kid': 123},
        );

        await expectLater(
          buildVerifier().verify(token),
          throwsA(isA<MalformedJwtException>()),
        );
      });
    });

    group('algorithm', () {
      // The signature is still a valid RS256 signature; only the declared
      // algorithm changes. A verifier that dispatched on the header would be
      // fooled, so each of these must be rejected before any key lookup.
      for (final algorithm in ['none', 'HS256', 'RS512', 'ES256']) {
        test('rejects "$algorithm"', () async {
          final token = await mintToken(
            payload: validPayload(),
            header: {'alg': algorithm},
          );

          await expectLater(
            buildVerifier().verify(token),
            throwsA(isA<UnsupportedJwtException>()),
          );
        });
      }

      test('rejects a missing algorithm', () async {
        final token = await mintToken(
          payload: validPayload(),
          header: {'alg': null},
        );

        await expectLater(
          buildVerifier().verify(token),
          throwsA(
            isA<UnsupportedJwtException>().having(
              (e) => e.message,
              'message',
              'The token has no "alg" (algorithm) header parameter.',
            ),
          ),
        );
      });

      test('rejects a non-string algorithm', () async {
        final token = await mintToken(
          payload: validPayload(),
          header: {'alg': 123},
        );

        await expectLater(
          buildVerifier().verify(token),
          throwsA(isA<MalformedJwtException>()),
        );
      });
    });

    group('critical header parameter', () {
      test('rejects an unsupported extension', () async {
        // The example from RFC 7515 §4.1.11.
        final token = await mintToken(
          payload: validPayload(),
          header: {
            'crit': ['exp'],
            'exp': 1363284000,
          },
        );

        await expectLater(
          buildVerifier().verify(token),
          throwsA(isA<UnsupportedJwtException>()),
        );
      });

      test('rejects an empty list', () async {
        // RFC 7515 forbids producers from sending this, so it isn't treated
        // as listing no extensions.
        final token = await mintToken(
          payload: validPayload(),
          header: {'crit': <String>[]},
        );

        await expectLater(
          buildVerifier().verify(token),
          throwsA(isA<UnsupportedJwtException>()),
        );
      });
    });

    group('issuer', () {
      test('rejects a mismatch', () async {
        final token = await mintToken(
          payload: validPayload({'iss': 'https://evil.example.com'}),
        );

        await expectLater(
          buildVerifier().verify(token),
          throwsA(isA<InvalidJwtIssuerException>()),
        );
      });

      test('rejects a missing issuer when issuers are configured', () async {
        final token = await mintToken(payload: validPayload({'iss': #absent}));

        await expectLater(
          buildVerifier().verify(token),
          throwsA(
            isA<InvalidJwtIssuerException>().having(
              (e) => e.message,
              'message',
              'The token has no "iss" (issuer) claim, but one of $_issuer '
                  'was expected.',
            ),
          ),
        );
      });

      test('rejects a non-string issuer', () async {
        final token = await mintToken(payload: validPayload({'iss': 123}));

        await expectLater(
          buildVerifier().verify(token),
          throwsA(isA<MalformedJwtClaimsException>()),
        );
      });

      test(
        'rejects a non-string issuer when no issuers are configured',
        () async {
          final token = await mintToken(payload: validPayload({'iss': 123}));

          await expectLater(
            buildVerifier(issuers: null).verify(token),
            throwsA(isA<MalformedJwtClaimsException>()),
          );
        },
      );

      test('accepts any of several configured issuers', () async {
        final token = await mintToken(payload: validPayload());

        final jwt = await buildVerifier(
          issuers: {'https://other.example.com', _issuer},
        ).verify(token);

        expect(jwt.issuer, _issuer);
      });

      test('skips the check when no issuers are configured', () async {
        final token = await mintToken(payload: validPayload({'iss': #absent}));

        final jwt = await buildVerifier(issuers: null).verify(token);

        expect(jwt.issuer, isNull);
      });
    });

    group('audience', () {
      test('accepts a list of allowed audiences', () async {
        final token = await mintToken(
          payload: validPayload({
            'aud': ['other', _audience],
          }),
        );

        final jwt = await buildVerifier(audiences: {'other', _audience})
            .verify(token);

        expect(jwt.audience, ['other', _audience]);
      });

      test('rejects a list containing a disallowed audience', () async {
        // OpenID Connect Core 1.0 §3.1.3.7: a token that is also intended
        // for an untrusted audience must be rejected, even though it names
        // this one too.
        final token = await mintToken(
          payload: validPayload({
            'aud': ['other', _audience],
          }),
        );

        await expectLater(
          buildVerifier().verify(token),
          throwsA(isA<InvalidJwtAudienceException>()),
        );
      });

      test('rejects an empty audience list', () async {
        final token = await mintToken(
          payload: validPayload({'aud': <String>[]}),
        );

        await expectLater(
          buildVerifier().verify(token),
          throwsA(isA<InvalidJwtAudienceException>()),
        );
      });

      test('rejects a list containing a non-string audience', () async {
        final token = await mintToken(
          payload: validPayload({
            'aud': [_audience, 123],
          }),
        );

        await expectLater(
          buildVerifier().verify(token),
          throwsA(isA<MalformedJwtClaimsException>()),
        );
      });

      test('rejects a mismatch', () async {
        final token = await mintToken(
          payload: validPayload({'aud': 'someone-else'}),
        );

        await expectLater(
          buildVerifier().verify(token),
          throwsA(isA<InvalidJwtAudienceException>()),
        );
      });

      test('rejects a superstring rather than matching loosely', () async {
        // Guards against the substring matching the previous Firebase
        // functions implementation used.
        final token = await mintToken(
          payload: validPayload({'aud': 'not-$_audience-really'}),
        );

        await expectLater(
          buildVerifier().verify(token),
          throwsA(isA<InvalidJwtAudienceException>()),
        );
      });

      test(
        'rejects a missing audience when audiences are configured',
        () async {
          final token = await mintToken(
            payload: validPayload({'aud': #absent}),
          );

          await expectLater(
            buildVerifier().verify(token),
            throwsA(isA<InvalidJwtAudienceException>()),
          );
        },
      );

      test('skips the check when no audiences are configured', () async {
        final token = await mintToken(
          payload: validPayload({'aud': 'anything'}),
        );

        final jwt = await buildVerifier(audiences: null).verify(token);

        expect(jwt.audience, ['anything']);
      });

      test(
        'rejects a malformed audience when no audiences are configured',
        () async {
          for (final audience in [
            [_audience, 123],
            123,
            {'name': _audience},
          ]) {
            final token = await mintToken(
              payload: validPayload({'aud': audience}),
            );

            await expectLater(
              buildVerifier(audiences: null).verify(token),
              throwsA(isA<MalformedJwtClaimsException>()),
              reason: '$audience',
            );
          }
        },
      );

      test('treats a null audience as absent', () async {
        final token = await mintToken(payload: validPayload({'aud': null}));

        final jwt = await buildVerifier(audiences: null).verify(token);

        expect(jwt.audience, isEmpty);
      });
    });

    group('expiration', () {
      test('rejects an expired token', () async {
        final token = await mintToken(
          payload: validPayload({
            'exp': _numericDate(_now.subtract(const Duration(hours: 1))),
          }),
        );

        await expectLater(
          buildVerifier().verify(token),
          throwsA(isA<JwtExpiredException>()),
        );
      });

      test('accepts a token expired within the skew tolerance', () async {
        final token = await mintToken(
          payload: validPayload({
            'exp': _numericDate(_now.subtract(const Duration(minutes: 2))),
          }),
        );

        await expectLater(buildVerifier().verify(token), completes);
      });

      test('rejects a token expired beyond the skew tolerance', () async {
        final token = await mintToken(
          payload: validPayload({
            'exp': _numericDate(_now.subtract(const Duration(minutes: 6))),
          }),
        );

        await expectLater(
          buildVerifier().verify(token),
          throwsA(isA<JwtExpiredException>()),
        );
      });

      test('honors a custom skew tolerance', () async {
        final token = await mintToken(
          payload: validPayload({
            'exp': _numericDate(_now.subtract(const Duration(minutes: 2))),
          }),
        );

        await expectLater(
          buildVerifier(clockSkewTolerance: Duration.zero).verify(token),
          throwsA(isA<JwtExpiredException>()),
        );
      });

      test('rejects a token with no exp claim', () async {
        // A token without an expiry would otherwise be valid forever.
        final token = await mintToken(payload: validPayload({'exp': #absent}));

        await expectLater(
          buildVerifier().verify(token),
          throwsA(isA<MalformedJwtClaimsException>()),
        );
      });

      test('rejects a null exp claim', () async {
        final token = await mintToken(payload: validPayload({'exp': null}));

        await expectLater(
          buildVerifier().verify(token),
          throwsA(isA<MalformedJwtClaimsException>()),
        );
      });

      test('rejects an exp that is not a number', () async {
        final token = await mintToken(payload: validPayload({'exp': 'soon'}));

        await expectLater(
          buildVerifier().verify(token),
          throwsA(isA<MalformedJwtClaimsException>()),
        );
      });

      test('accepts the largest exp that DateTime can represent', () async {
        // Adding the skew tolerance to this would overflow `DateTime`.
        final token = await mintToken(
          payload: validPayload({'exp': 8640000000000}),
        );

        final jwt = await buildVerifier().verify(token);

        expect(
          jwt.expiry,
          DateTime.fromMillisecondsSinceEpoch(8640000000000000, isUtc: true),
        );
      });

      test('rejects an exp beyond the range of DateTime', () async {
        // On native platforms, converting this to milliseconds would
        // overflow and wrap around to 1969.
        final token = await mintToken(payload: validPayload({'exp': 1e19}));

        await expectLater(
          buildVerifier().verify(token),
          throwsA(isA<MalformedJwtClaimsException>()),
        );
      });

      test('rejects an exp whose milliseconds overflow a 64-bit int', () async {
        // This is 2^64 / 1000, rounded up, so on native platforms
        // multiplying it by 1000 as an integer would wrap around to 384, a
        // valid time in 1970.
        final token = await mintToken(
          payload: validPayload({'exp': 18446744073709552}),
        );

        await expectLater(
          buildVerifier().verify(token),
          throwsA(isA<MalformedJwtClaimsException>()),
        );
      });

      test('rejects an exp too large for a double', () async {
        // `1e400` is valid JSON, but `jsonDecode` turns it into infinity.
        final token = await mintToken(
          payload: validPayload({'exp': 0}),
          editPayloadJson: (json) =>
              json.replaceFirst('"exp":0', '"exp":1e400'),
        );

        await expectLater(
          buildVerifier().verify(token),
          throwsA(isA<MalformedJwtClaimsException>()),
        );
      });

      test('keeps the fractional part of an exp', () async {
        final token = await mintToken(
          payload: validPayload({
            'exp': _numericDate(_now.add(const Duration(hours: 1))) + 0.5,
          }),
        );

        final jwt = await buildVerifier().verify(token);

        expect(
          jwt.expiry,
          _now.add(const Duration(hours: 1, milliseconds: 500)),
        );
      });
    });

    group('not before', () {
      test('exposes nbf when present', () async {
        final notBefore = _now.subtract(const Duration(minutes: 1));
        final token = await mintToken(
          payload: validPayload({'nbf': _numericDate(notBefore)}),
        );

        final jwt = await buildVerifier().verify(token);

        expect(jwt.notBefore, notBefore);
      });

      test('accepts a token whose nbf equals now', () async {
        final notBefore = _now;
        final token = await mintToken(
          payload: validPayload({'nbf': _numericDate(notBefore)}),
        );

        final jwt = await buildVerifier(clockSkewTolerance: Duration.zero)
            .verify(token);

        expect(jwt.notBefore, notBefore);
      });

      test(
        'accepts a token whose nbf equals now plus the skew tolerance',
        () async {
          final notBefore = _now.add(JwtVerifier.defaultClockSkewTolerance);
          final token = await mintToken(
            payload: validPayload({'nbf': _numericDate(notBefore)}),
          );

          final jwt = await buildVerifier().verify(token);

          expect(jwt.notBefore, notBefore);
        },
      );

      test('rejects a token valid beyond the skew tolerance ahead', () async {
        final notBefore = _now.add(
          JwtVerifier.defaultClockSkewTolerance + const Duration(seconds: 1),
        );
        final token = await mintToken(
          payload: validPayload({'nbf': _numericDate(notBefore)}),
        );

        await expectLater(
          buildVerifier().verify(token),
          throwsA(isA<JwtNotYetValidException>()),
        );
      });

      test('honors a custom skew tolerance', () async {
        final notBefore = _now.add(const Duration(seconds: 1));
        final token = await mintToken(
          payload: validPayload({'nbf': _numericDate(notBefore)}),
        );

        await expectLater(
          buildVerifier(clockSkewTolerance: Duration.zero).verify(token),
          throwsA(isA<JwtNotYetValidException>()),
        );
      });

      test('accepts a token with no nbf claim', () async {
        final token = await mintToken(payload: validPayload({'nbf': #absent}));

        final jwt = await buildVerifier().verify(token);

        expect(jwt.notBefore, isNull);
      });

      test('treats a null nbf as absent', () async {
        final token = await mintToken(payload: validPayload({'nbf': null}));

        final jwt = await buildVerifier().verify(token);

        expect(jwt.notBefore, isNull);
      });

      test('rejects an nbf that is not a number', () async {
        final token = await mintToken(
          payload: validPayload({'nbf': '9999999999'}),
        );

        await expectLater(
          buildVerifier().verify(token),
          throwsA(isA<MalformedJwtClaimsException>()),
        );
      });

      test('accepts the smallest nbf that DateTime can represent', () async {
        // Subtracting the skew tolerance from this would overflow `DateTime`.
        final notBefore = DateTime.fromMillisecondsSinceEpoch(
          -8640000000000000,
          isUtc: true,
        );
        final token = await mintToken(
          payload: validPayload({'nbf': _numericDate(notBefore)}),
        );

        final jwt = await buildVerifier().verify(token);

        expect(jwt.notBefore, notBefore);
      });

      test('rejects an nbf before the range of DateTime', () async {
        final token = await mintToken(
          payload: validPayload({'nbf': -8640000000001}),
        );

        await expectLater(
          buildVerifier().verify(token),
          throwsA(isA<MalformedJwtClaimsException>()),
        );
      });

      test('rejects an nbf beyond the range of DateTime', () async {
        final token = await mintToken(
          payload: validPayload({'nbf': 8640000000001}),
        );

        await expectLater(
          buildVerifier().verify(token),
          throwsA(isA<MalformedJwtClaimsException>()),
        );
      });

      test('keeps the fractional part of an nbf', () async {
        final notBefore = _now
            .subtract(const Duration(minutes: 1))
            .add(const Duration(milliseconds: 500));
        final token = await mintToken(
          payload: validPayload({
            'nbf': notBefore.millisecondsSinceEpoch / 1000,
          }),
        );

        final jwt = await buildVerifier().verify(token);

        expect(jwt.notBefore, notBefore);
      });
    });

    group('issued at', () {
      test('rejects a token issued beyond the skew tolerance ahead', () async {
        final token = await mintToken(
          payload: validPayload({
            'iat': _numericDate(_now.add(const Duration(minutes: 6))),
          }),
        );

        await expectLater(
          buildVerifier().verify(token),
          throwsA(isA<JwtIssuedInFutureException>()),
        );
      });

      test('accepts a token issued slightly ahead', () async {
        final token = await mintToken(
          payload: validPayload({
            'iat': _numericDate(_now.add(const Duration(minutes: 2))),
          }),
        );

        await expectLater(buildVerifier().verify(token), completes);
      });

      test('accepts a token with no iat claim', () async {
        final token = await mintToken(payload: validPayload({'iat': #absent}));

        final jwt = await buildVerifier().verify(token);

        expect(jwt.issuedAt, isNull);
      });

      test('treats a null iat as absent', () async {
        final token = await mintToken(payload: validPayload({'iat': null}));

        final jwt = await buildVerifier().verify(token);

        expect(jwt.issuedAt, isNull);
      });

      test('rejects an iat that is not a number', () async {
        final token = await mintToken(
          payload: validPayload({'iat': '9999999999'}),
        );

        await expectLater(
          buildVerifier().verify(token),
          throwsA(isA<MalformedJwtClaimsException>()),
        );
      });

      test('accepts the smallest iat that DateTime can represent', () async {
        // Subtracting the skew tolerance from this would overflow
        // `DateTime`.
        final token = await mintToken(
          payload: validPayload({'iat': -8640000000000}),
        );

        final jwt = await buildVerifier().verify(token);

        expect(
          jwt.issuedAt,
          DateTime.fromMillisecondsSinceEpoch(-8640000000000000, isUtc: true),
        );
      });

      test('rejects an iat before the range of DateTime', () async {
        final token = await mintToken(
          payload: validPayload({'iat': -8640000000001}),
        );

        await expectLater(
          buildVerifier().verify(token),
          throwsA(isA<MalformedJwtClaimsException>()),
        );
      });

      test('rejects an iat beyond the range of DateTime', () async {
        final token = await mintToken(
          payload: validPayload({'iat': 8640000000001}),
        );

        await expectLater(
          buildVerifier().verify(token),
          throwsA(isA<MalformedJwtClaimsException>()),
        );
      });
    });

    group('subject', () {
      test('is exposed when present', () async {
        final token = await mintToken(payload: validPayload());

        expect((await buildVerifier().verify(token)).subject, 'user-123');
      });

      test('is null rather than fatal when absent', () async {
        // Some Google tokens, such as Firebase beforeSendEmail events,
        // legitimately omit `sub`, and neither reference verifier requires
        // it.
        final token = await mintToken(payload: validPayload({'sub': #absent}));

        expect((await buildVerifier().verify(token)).subject, isNull);
      });

      test('rejects a non-string subject', () async {
        final token = await mintToken(payload: validPayload({'sub': 123}));

        await expectLater(
          buildVerifier().verify(token),
          throwsA(isA<MalformedJwtClaimsException>()),
        );
      });
    });

    group('email claims', () {
      test('exposes email', () async {
        final token = await mintToken(
          payload: validPayload({'email': 'user@example.com'}),
        );

        expect((await buildVerifier().verify(token)).email, 'user@example.com');
      });

      test('rejects a non-string email', () async {
        final token = await mintToken(payload: validPayload({'email': 123}));

        await expectLater(
          buildVerifier().verify(token),
          throwsA(isA<MalformedJwtClaimsException>()),
        );
      });

      test('isEmailVerified accepts the boolean true', () async {
        final token = await mintToken(
          payload: validPayload({'email_verified': true}),
        );

        expect((await buildVerifier().verify(token)).isEmailVerified, isTrue);
      });

      test('isEmailVerified accepts the string "true"', () async {
        // Google emits both forms; Java coerces them the same way.
        final token = await mintToken(
          payload: validPayload({'email_verified': 'true'}),
        );

        expect((await buildVerifier().verify(token)).isEmailVerified, isTrue);
      });

      test('isEmailVerified is false when absent or falsy', () async {
        for (final value in [false, 'false', 'yes', #absent]) {
          final token = await mintToken(
            payload: validPayload({'email_verified': value}),
          );

          expect(
            (await buildVerifier().verify(token)).isEmailVerified,
            isFalse,
            reason: 'for $value',
          );
        }
      });

      test('rejects a numeric email_verified', () async {
        final token = await mintToken(
          payload: validPayload({'email_verified': 0}),
        );

        await expectLater(
          buildVerifier().verify(token),
          throwsA(isA<MalformedJwtClaimsException>()),
        );
      });
    });

    test('surfaces a key fetch failure as JwtKeyFetchException', () async {
      final verifier = JwtVerifier(
        jwksUri: _jwksUri,
        issuers: const {_issuer},
        audiences: const {_audience},
        clock: () => _now,
        clientFactory: () =>
            MockClient((_) async => http.Response('down', 503)),
      );
      final token = await mintToken(payload: validPayload());

      await expectLater(
        verifier.verify(token),
        throwsA(isA<JwtKeyFetchException>()),
      );
    });

    test(
      'refreshKeys throws JwtKeyFetchException when fetching fails',
      () async {
        final verifier = JwtVerifier(
          jwksUri: _jwksUri,
          issuers: const {_issuer},
          audiences: const {_audience},
          clock: () => _now,
          clientFactory: () =>
              MockClient((_) async => http.Response('down', 503)),
        );

        await expectLater(
          verifier.refreshKeys(),
          throwsA(isA<JwtKeyFetchException>()),
        );
      },
    );

    test('verifies against a legacy certificate map endpoint', () async {
      final verifier = JwtVerifier(
        jwksUri: _jwksUri,
        issuers: const {_issuer},
        audiences: const {_audience},
        clock: () => _now,
        clientFactory: () => MockClient(
          (_) async =>
              http.Response(jsonEncode({_keyId: testCertificatePem}), 200),
        ),
      );
      final token = await mintToken(payload: validPayload());

      expect((await verifier.verify(token)).subject, 'user-123');
    });

    test(
      'verifies a GitHub Actions OIDC token',
      () async {
        // Request a token the same way `core.getIDToken()` from
        // `@actions/core` does.
        const audience = 'google-cloud-dart-test';
        final requestUrl = Uri.parse(_githubTokenRequestUrl!);
        final response = await http.get(
          requestUrl.replace(
            queryParameters: {
              ...requestUrl.queryParameters,
              'audience': audience,
            },
          ),
          headers: {'Authorization': 'Bearer $_githubTokenRequestToken'},
        );
        expect(response.statusCode, 200, reason: response.body);
        final token =
            (jsonDecode(response.body) as Map<String, Object?>)['value']!
                as String;

        final verifier = JwtVerifier(
          jwksUri: Uri.https(
            'token.actions.githubusercontent.com',
            '/.well-known/jwks',
          ),
          issuers: const {'https://token.actions.githubusercontent.com'},
          audiences: const {audience},
        );
        final jwt = await verifier.verify(token);

        final repository = readEnvironment('GITHUB_REPOSITORY');
        expect(jwt.subject, startsWith('repo:$repository:'));
        expect(jwt.claims['repository'], repository);
      },
      skip: _githubTokenRequestUrl == null || _githubTokenRequestToken == null
          ? 'Requires a GitHub Actions job with "id-token: write" permission'
          : null,
    );
  });
}

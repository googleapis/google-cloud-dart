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

/// See go/cloud-sdk:disallow-automatic-http-3xx-redirects for required test
/// cases.
@TestOn('vm')
library;

import 'dart:convert';
import 'dart:io';

import 'package:google_cloud_auth/google_cloud_auth.dart';
import 'package:google_cloud_auth/src/compute_engine_credentials.dart';
import 'package:google_cloud_auth/src/jwks/jwks_cache.dart';
import 'package:http/http.dart' as http;
import 'package:test/test.dart';

import 'test_utils.dart';

/// Redirects requests targeting `_hostToRewrite` to `_originUrl` while
/// preserving `followRedirects` and delegating to a real `http.Client`.
///
/// This is used to test redirects in code that does not provide a mechanism to
/// override the URL that it targets (i.e. [ComputeEngineCredentials] and
/// [UserCredentials]).
final class _HostRewritingClient extends http.BaseClient {
  final http.Client _inner;
  final String _hostToRewrite;
  final Uri _originUrl;

  _HostRewritingClient(this._inner, this._hostToRewrite, this._originUrl);

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    if (request.url.host != _hostToRewrite) {
      return _inner.send(request);
    }
    final rewritten =
        http.Request(
            request.method,
            _originUrl.replace(
              path: request.url.path,
              query: request.url.hasQuery ? request.url.query : null,
            ),
          )
          ..followRedirects = request.followRedirects
          ..maxRedirects = request.maxRedirects
          ..headers.addAll(request.headers)
          ..bodyBytes = await request.finalize().toBytes();
    return _inner.send(rewritten);
  }

  @override
  void close() => _inner.close();
}

void main() {
  for (final statusCode in [301, 302, 303, 307, 308]) {
    group('HTTP $statusCode redirect', () {
      test(
        'ServiceAccountCredentials.accessToken does not follow redirect',
        () async {
          var targetHits = 0;
          final target = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
          addTearDown(target.close);
          target.listen((request) async {
            targetHits++;
            await request.drain<void>();
            request.response
              ..statusCode = HttpStatus.ok
              ..headers.contentType = ContentType.json
              ..write(
                jsonEncode({
                  'access_token': 'leaked-token',
                  'expires_in': 3600,
                }),
              );
            await request.response.close();
          });

          final targetUrl = Uri.http(
            '${target.address.address}:${target.port}',
            '/token',
          );
          var originHits = 0;
          final origin = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
          addTearDown(origin.close);
          origin.listen((request) async {
            originHits++;
            await request.drain<void>();
            request.response
              ..statusCode = statusCode
              ..headers.set(HttpHeaders.locationHeader, targetUrl.toString())
              ..write('Redirected');
            await request.response.close();
          });

          final credentials = await ServiceAccountCredentials.fromPkcs8(
            clientEmail: 'sa@test-project.iam.gserviceaccount.com',
            privateKeyPkcs8: testPrivateKey,
            tokenUri: Uri.http(
              '${origin.address.address}:${origin.port}',
              '/token',
            ),
          );
          final client = http.Client();
          addTearDown(client.close);

          await expectLater(
            () => credentials.accessToken(client: client),
            throwsA(
              isA<CredentialException>()
                  .having((e) => e.message, 'message', contains('$statusCode'))
                  .having(
                    (e) => e.toString(),
                    'toString()',
                    isNot(contains(targetUrl.toString())),
                  )
                  .having(
                    (e) => e.toString(),
                    'toString()',
                    isNot(contains('PRIVATE KEY')),
                  ),
            ),
          );
          expect(originHits, 1);
          expect(targetHits, 0);
        },
      );

      test('UserCredentials.accessToken does not follow redirect', () async {
        var targetHits = 0;
        final target = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(target.close);
        target.listen((request) async {
          targetHits++;
          await request.drain<void>();
          request.response
            ..statusCode = HttpStatus.ok
            ..headers.contentType = ContentType.json
            ..write(
              jsonEncode({'access_token': 'leaked-token', 'expires_in': 3600}),
            );
          await request.response.close();
        });

        final targetUrl = Uri.http(
          '${target.address.address}:${target.port}',
          '/token',
        );
        var originHits = 0;
        final origin = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(origin.close);
        origin.listen((request) async {
          originHits++;
          await request.drain<void>();
          request.response
            ..statusCode = statusCode
            ..headers.set(HttpHeaders.locationHeader, targetUrl.toString())
            ..write('Redirected');
          await request.response.close();
        });

        const clientSecret = 'super-secret-client-secret';
        const refreshToken = 'super-secret-refresh-token';
        final credentials = UserCredentials.fromAuthorizedUserInfo({
          'client_id': 'test-client-id',
          'client_secret': clientSecret,
          'refresh_token': refreshToken,
        });
        final client = _HostRewritingClient(
          http.Client(),
          'oauth2.googleapis.com',
          Uri.http('${origin.address.address}:${origin.port}'),
        );
        addTearDown(client.close);

        await expectLater(
          () => credentials.accessToken(client: client),
          throwsA(
            isA<CredentialException>()
                .having((e) => e.message, 'message', contains('$statusCode'))
                .having(
                  (e) => e.toString(),
                  'toString()',
                  isNot(contains(targetUrl.toString())),
                )
                .having(
                  (e) => e.toString(),
                  'toString()',
                  isNot(contains(clientSecret)),
                )
                .having(
                  (e) => e.toString(),
                  'toString()',
                  isNot(contains(refreshToken)),
                ),
          ),
        );
        expect(originHits, 1);
        expect(targetHits, 0);
      });

      test(
        'ComputeEngineCredentials.isOnComputeEngine does not follow redirect',
        () async {
          var targetHits = 0;
          final target = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
          addTearDown(target.close);
          target.listen((request) {
            targetHits++;
            request.response
              ..statusCode = HttpStatus.ok
              ..headers.set('Metadata-Flavor', 'Google')
              ..close();
          });

          final targetUrl = Uri.http(
            '${target.address.address}:${target.port}',
            '/computeMetadata/v1/',
          );
          var originHits = 0;
          final origin = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
          addTearDown(origin.close);
          origin.listen((request) {
            originHits++;
            request.response
              ..statusCode = statusCode
              ..headers.set(HttpHeaders.locationHeader, targetUrl.toString())
              ..close();
          });

          final client = http.Client();
          addTearDown(client.close);

          final result = await internalIsOnComputeEngine(
            client: client,
            readEnvironment: (name) => name == 'GCE_METADATA_HOST'
                ? '${origin.address.address}:${origin.port}'
                : null,
          );
          expect(result, isFalse);
          expect(originHits, 1);
          expect(targetHits, 0);
        },
      );

      test(
        'ComputeEngineCredentials.create email does not follow redirect',
        () async {
          var targetHits = 0;
          final target = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
          addTearDown(target.close);
          target.listen((request) {
            targetHits++;
            request.response
              ..statusCode = HttpStatus.ok
              ..write('leaked@iam.gserviceaccount.com')
              ..close();
          });

          final targetUrl = Uri.http(
            '${target.address.address}:${target.port}',
            '/computeMetadata/v1/instance/service-accounts/default/email',
          );
          var originHits = 0;
          final origin = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
          addTearDown(origin.close);
          origin.listen((request) {
            originHits++;
            request.response
              ..statusCode = statusCode
              ..headers.set(HttpHeaders.locationHeader, targetUrl.toString())
              ..write('Redirected')
              ..close();
          });

          final client = http.Client();
          addTearDown(client.close);

          await expectLater(
            () => ComputeEngineCredentials.create(
              client: client,
              metadataHost: '${origin.address.address}:${origin.port}',
            ),
            throwsA(
              isA<CredentialException>()
                  .having((e) => e.message, 'message', contains('$statusCode'))
                  .having(
                    (e) => e.toString(),
                    'toString()',
                    isNot(contains(targetUrl.toString())),
                  ),
            ),
          );
          expect(originHits, 1);
          expect(targetHits, 0);
        },
      );

      test('ComputeEngineCredentials.create universe domain request does not '
          'follow redirect', () async {
        var targetHits = 0;
        final target = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(target.close);
        target.listen((request) {
          targetHits++;
          request.response
            ..statusCode = HttpStatus.ok
            ..write('googleapis.com')
            ..close();
        });

        final targetUrl = Uri.http(
          '${target.address.address}:${target.port}',
          '/computeMetadata/v1/universe/universe-domain',
        );
        var originHits = 0;
        final origin = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(origin.close);
        origin.listen((request) {
          originHits++;
          request.response
            ..statusCode = statusCode
            ..headers.set(HttpHeaders.locationHeader, targetUrl.toString())
            ..write('Redirected')
            ..close();
        });

        final client = http.Client();
        addTearDown(client.close);

        await expectLater(
          () => ComputeEngineCredentials.create(
            client: client,
            clientEmail: 'sa@test-project.iam.gserviceaccount.com',
            metadataHost: '${origin.address.address}:${origin.port}',
          ),
          throwsA(
            isA<CredentialException>()
                .having((e) => e.message, 'message', contains('$statusCode'))
                .having(
                  (e) => e.toString(),
                  'toString()',
                  isNot(contains(targetUrl.toString())),
                ),
          ),
        );
        expect(originHits, 1);
        expect(targetHits, 0);
      });

      test(
        'ComputeEngineCredentials.accessToken does not follow redirect',
        () async {
          var targetHits = 0;
          final target = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
          addTearDown(target.close);
          target.listen((request) {
            targetHits++;
            request.response
              ..statusCode = HttpStatus.ok
              ..headers.contentType = ContentType.json
              ..write(
                jsonEncode({
                  'access_token': 'leaked-token',
                  'expires_in': 3600,
                }),
              )
              ..close();
          });

          final targetUrl = Uri.http(
            '${target.address.address}:${target.port}',
            '/computeMetadata/v1/instance/service-accounts/default/token',
          );
          var originHits = 0;
          final origin = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
          addTearDown(origin.close);
          origin.listen((request) {
            originHits++;
            request.response
              ..statusCode = statusCode
              ..headers.set(HttpHeaders.locationHeader, targetUrl.toString())
              ..write('Redirected')
              ..close();
          });

          final client = http.Client();
          addTearDown(client.close);
          final credentials = await ComputeEngineCredentials.create(
            client: client,
            clientEmail: 'sa@test-project.iam.gserviceaccount.com',
            universeDomain: 'googleapis.com',
            metadataHost: '${origin.address.address}:${origin.port}',
          );

          await expectLater(
            () => credentials.accessToken(client: client),
            throwsA(
              isA<CredentialException>()
                  .having((e) => e.message, 'message', contains('$statusCode'))
                  .having(
                    (e) => e.toString(),
                    'toString()',
                    isNot(contains(targetUrl.toString())),
                  ),
            ),
          );
          expect(originHits, 1);
          expect(targetHits, 0);
        },
      );

      test('ComputeEngineCredentials.sign does not follow redirect', () async {
        const secretToken = 'secret-bearer-token';
        var targetHits = 0;
        final target = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(target.close);
        target.listen((request) async {
          targetHits++;
          await request.drain<void>();
          request.response
            ..statusCode = HttpStatus.ok
            ..headers.contentType = ContentType.json
            ..write(
              jsonEncode({
                'signedBlob': base64.encode([1, 2, 3]),
              }),
            );
          await request.response.close();
        });

        final targetUrl = Uri.http(
          '${target.address.address}:${target.port}',
          '/signBlob',
        );
        var signHits = 0;
        final origin = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(origin.close);
        origin.listen((request) async {
          await request.drain<void>();
          if (request.uri.path.endsWith('/token')) {
            request.response
              ..statusCode = HttpStatus.ok
              ..headers.contentType = ContentType.json
              ..write(
                jsonEncode({'access_token': secretToken, 'expires_in': 3600}),
              );
          } else {
            signHits++;
            request.response
              ..statusCode = statusCode
              ..headers.set(HttpHeaders.locationHeader, targetUrl.toString())
              ..write('Redirected');
          }
          await request.response.close();
        });

        final originHost = '${origin.address.address}:${origin.port}';
        final client = _HostRewritingClient(
          http.Client(),
          'iamcredentials.googleapis.com',
          Uri.http(originHost),
        );
        addTearDown(client.close);
        final credentials = await ComputeEngineCredentials.create(
          client: client,
          clientEmail: 'sa@test-project.iam.gserviceaccount.com',
          universeDomain: 'googleapis.com',
          metadataHost: originHost,
        );

        await expectLater(
          () => credentials.sign([1, 2, 3], client: client),
          throwsA(
            isA<SigningException>()
                .having((e) => e.message, 'message', contains('$statusCode'))
                .having(
                  (e) => e.toString(),
                  'toString()',
                  isNot(contains(targetUrl.toString())),
                )
                .having(
                  (e) => e.toString(),
                  'toString()',
                  isNot(contains(secretToken)),
                ),
          ),
        );
        expect(signHits, 1);
        expect(targetHits, 0);
      });

      test('JwksCache does not follow redirect', () async {
        final jwk = {
          ...await (await getTestPublicKey()).exportJsonWebKey(),
          'kid': 'test-key',
          'alg': 'RS256',
          'use': 'sig',
        };
        var targetHits = 0;
        final target = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(target.close);
        target.listen((request) {
          targetHits++;
          request.response
            ..statusCode = HttpStatus.ok
            ..headers.contentType = ContentType.json
            ..write(
              jsonEncode({
                'keys': [jwk],
              }),
            )
            ..close();
        });

        final targetUrl = Uri.http(
          '${target.address.address}:${target.port}',
          '/certs',
        );
        var originHits = 0;
        final origin = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(origin.close);
        origin.listen((request) {
          originHits++;
          request.response
            ..statusCode = statusCode
            ..headers.set(HttpHeaders.locationHeader, targetUrl.toString())
            ..write('Redirected')
            ..close();
        });

        final cache = JwksCache(
          uri: Uri.http('${origin.address.address}:${origin.port}', '/certs'),
        );

        await expectLater(
          () => cache.lookupKey('test-key'),
          throwsA(
            isA<TokenVerificationException>()
                .having((e) => e.message, 'message', contains('$statusCode'))
                .having(
                  (e) => e.toString(),
                  'toString()',
                  isNot(contains(targetUrl.toString())),
                ),
          ),
        );
        expect(originHits, 1);
        expect(targetHits, 0);
      });
    });
  }
}

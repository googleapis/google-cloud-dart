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

/// The servers started by [_startServers].
final class _Servers {
  /// The `host:port` of the origin server, which the test sends requests to.
  final String originAuthority;

  /// The URL, on the target server, that the origin server redirects to.
  final Uri targetUrl;

  /// The number of requests that the origin server answered with a redirect.
  int redirects = 0;

  _Servers(this.originAuthority, this.targetUrl);
}

/// Starts an origin server and the target server that it redirects to.
///
/// The origin server answers every request with [statusCode] and a `Location`
/// header that points to [targetPath] on the target server. To redirect only
/// some requests, pass [onOriginRequest], which writes the response to each
/// request and calls `redirect` for the requests that the origin server should
/// redirect.
///
/// The target server fails the test if a request reaches it.
///
/// Both servers are closed when the test ends.
Future<_Servers> _startServers(
  int statusCode, {
  required String targetPath,
  void Function(HttpRequest request, void Function() redirect)? onOriginRequest,
}) async {
  final target = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  addTearDown(target.close);
  final origin = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  addTearDown(origin.close);

  final servers = _Servers(
    '${origin.address.address}:${origin.port}',
    Uri.http('${target.address.address}:${target.port}', targetPath),
  );

  target.listen((request) async {
    // Answer the request before failing. Otherwise the client waits for a
    // response until the test times out.
    await request.drain<void>();
    await request.response.close();
    fail('The redirect to ${request.requestedUri} was followed');
  });

  origin.listen((request) async {
    await request.drain<void>();
    void redirect() {
      servers.redirects++;
      request.response
        ..statusCode = statusCode
        ..headers.set(HttpHeaders.locationHeader, servers.targetUrl.toString())
        ..write('Redirected');
    }

    if (onOriginRequest == null) {
      redirect();
    } else {
      onOriginRequest(request, redirect);
    }
    await request.response.close();
  });

  return servers;
}

void main() {
  for (final statusCode in [301, 302, 303, 307, 308]) {
    group('HTTP $statusCode redirect', () {
      test(
        'ServiceAccountCredentials.accessToken does not follow redirect',
        () async {
          final servers = await _startServers(statusCode, targetPath: '/token');

          final credentials = await ServiceAccountCredentials.fromPkcs8(
            clientEmail: 'sa@test-project.iam.gserviceaccount.com',
            privateKeyPkcs8: testPrivateKey,
            tokenUri: Uri.http(servers.originAuthority, '/token'),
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
                    isNot(contains(servers.targetUrl.toString())),
                  )
                  .having(
                    (e) => e.toString(),
                    'toString()',
                    isNot(contains('PRIVATE KEY')),
                  ),
            ),
          );
          expect(servers.redirects, 1);
        },
      );

      test('UserCredentials.accessToken does not follow redirect', () async {
        final servers = await _startServers(statusCode, targetPath: '/token');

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
          Uri.http(servers.originAuthority),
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
                  isNot(contains(servers.targetUrl.toString())),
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
        expect(servers.redirects, 1);
      });

      test(
        'ComputeEngineCredentials.isOnComputeEngine does not follow redirect',
        () async {
          final servers = await _startServers(
            statusCode,
            targetPath: '/computeMetadata/v1/',
          );

          final client = http.Client();
          addTearDown(client.close);

          final result = await internalIsOnComputeEngine(
            client: client,
            readEnvironment: (name) =>
                name == 'GCE_METADATA_HOST' ? servers.originAuthority : null,
          );
          expect(result, isFalse);
          expect(servers.redirects, 1);
        },
      );

      test(
        'ComputeEngineCredentials.create email does not follow redirect',
        () async {
          final servers = await _startServers(
            statusCode,
            targetPath:
                '/computeMetadata/v1/instance/service-accounts/default/email',
          );

          final client = http.Client();
          addTearDown(client.close);

          await expectLater(
            () => ComputeEngineCredentials.create(
              client: client,
              metadataHost: servers.originAuthority,
            ),
            throwsA(
              isA<CredentialException>()
                  .having((e) => e.message, 'message', contains('$statusCode'))
                  .having(
                    (e) => e.toString(),
                    'toString()',
                    isNot(contains(servers.targetUrl.toString())),
                  ),
            ),
          );
          expect(servers.redirects, 1);
        },
      );

      test('ComputeEngineCredentials.create universe domain request does not '
          'follow redirect', () async {
        final servers = await _startServers(
          statusCode,
          targetPath: '/computeMetadata/v1/universe/universe-domain',
        );

        final client = http.Client();
        addTearDown(client.close);

        await expectLater(
          () => ComputeEngineCredentials.create(
            client: client,
            clientEmail: 'sa@test-project.iam.gserviceaccount.com',
            metadataHost: servers.originAuthority,
          ),
          throwsA(
            isA<CredentialException>()
                .having((e) => e.message, 'message', contains('$statusCode'))
                .having(
                  (e) => e.toString(),
                  'toString()',
                  isNot(contains(servers.targetUrl.toString())),
                ),
          ),
        );
        expect(servers.redirects, 1);
      });

      test(
        'ComputeEngineCredentials.accessToken does not follow redirect',
        () async {
          final servers = await _startServers(
            statusCode,
            targetPath:
                '/computeMetadata/v1/instance/service-accounts/default/token',
          );

          final client = http.Client();
          addTearDown(client.close);
          final credentials = await ComputeEngineCredentials.create(
            client: client,
            clientEmail: 'sa@test-project.iam.gserviceaccount.com',
            universeDomain: 'googleapis.com',
            metadataHost: servers.originAuthority,
          );

          await expectLater(
            () => credentials.accessToken(client: client),
            throwsA(
              isA<CredentialException>()
                  .having((e) => e.message, 'message', contains('$statusCode'))
                  .having(
                    (e) => e.toString(),
                    'toString()',
                    isNot(contains(servers.targetUrl.toString())),
                  ),
            ),
          );
          expect(servers.redirects, 1);
        },
      );

      test('ComputeEngineCredentials.sign does not follow redirect', () async {
        const secretToken = 'secret-bearer-token';
        final servers = await _startServers(
          statusCode,
          targetPath: '/signBlob',
          onOriginRequest: (request, redirect) {
            if (request.uri.path.endsWith('/token')) {
              request.response
                ..statusCode = HttpStatus.ok
                ..headers.contentType = ContentType.json
                ..write(
                  jsonEncode({'access_token': secretToken, 'expires_in': 3600}),
                );
            } else {
              redirect();
            }
          },
        );

        final client = _HostRewritingClient(
          http.Client(),
          'iamcredentials.googleapis.com',
          Uri.http(servers.originAuthority),
        );
        addTearDown(client.close);
        final credentials = await ComputeEngineCredentials.create(
          client: client,
          clientEmail: 'sa@test-project.iam.gserviceaccount.com',
          universeDomain: 'googleapis.com',
          metadataHost: servers.originAuthority,
        );

        await expectLater(
          () => credentials.sign([1, 2, 3], client: client),
          throwsA(
            isA<SigningException>()
                .having((e) => e.message, 'message', contains('$statusCode'))
                .having(
                  (e) => e.toString(),
                  'toString()',
                  isNot(contains(servers.targetUrl.toString())),
                )
                .having(
                  (e) => e.toString(),
                  'toString()',
                  isNot(contains(secretToken)),
                ),
          ),
        );
        expect(servers.redirects, 1);
      });

      test('JwksCache does not follow redirect', () async {
        final servers = await _startServers(statusCode, targetPath: '/certs');

        final cache = JwksCache(
          uri: Uri.http(servers.originAuthority, '/certs'),
        );

        await expectLater(
          () => cache.lookupKey('test-key'),
          throwsA(
            isA<JwtKeyFetchException>()
                .having((e) => e.message, 'message', contains('$statusCode'))
                .having(
                  (e) => e.toString(),
                  'toString()',
                  isNot(contains(servers.targetUrl.toString())),
                ),
          ),
        );
        expect(servers.redirects, 1);
      });
    });
  }
}

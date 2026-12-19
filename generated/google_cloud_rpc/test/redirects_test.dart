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

import 'dart:io';

import 'package:google_cloud_protobuf/protobuf.dart';
import 'package:google_cloud_rpc/exceptions.dart';
import 'package:google_cloud_rpc/retry.dart';
import 'package:google_cloud_rpc/service_client.dart';
import 'package:http/http.dart' as http;
import 'package:test/test.dart';

final class _TestBody extends JsonEncodable {
  final String secret;
  _TestBody(this.secret);

  @override
  Object? toJson() => {'secret': secret};
}

/// The servers started by [_startServers].
final class _Servers {
  /// The URL, on the origin server, that the test sends requests to.
  final Uri originUrl;

  /// The URL, on the target server, that the origin server redirects to.
  final Uri targetUrl;

  /// The number of requests that the origin server answered with a redirect.
  int redirects = 0;

  _Servers(this.originUrl, this.targetUrl);
}

/// Starts an origin server and the target server that it redirects to.
///
/// The origin server answers every request with [statusCode] and a `Location`
/// header that points to the target server.
///
/// The target server fails the test if a request reaches it.
///
/// Both servers are closed when the test ends.
Future<_Servers> _startServers(int statusCode) async {
  final target = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  addTearDown(target.close);
  final origin = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  addTearDown(origin.close);

  final servers = _Servers(
    Uri.http('${origin.address.address}:${origin.port}', '/origin'),
    Uri.http('${target.address.address}:${target.port}', '/target'),
  );

  target.listen((request) async {
    // Answer the request before failing. Otherwise the client waits for a
    // response until the test times out.
    await request.drain<void>();
    await request.response.close();
    fail('The redirect to ${request.requestedUri} was followed');
  });

  origin.listen((request) async {
    servers.redirects++;
    await request.drain<void>();
    request.response
      ..statusCode = statusCode
      ..headers.set(HttpHeaders.locationHeader, servers.targetUrl.toString())
      ..write('Redirected');
    await request.response.close();
  });

  return servers;
}

void main() {
  const retryAllCodes = ExponentialRetry.onCodes(
    [
      Code.cancelled,
      Code.unknown,
      Code.invalidArgument,
      Code.deadlineExceeded,
      Code.notFound,
      Code.alreadyExists,
      Code.permissionDenied,
      Code.resourceExhausted,
      Code.failedPrecondition,
      Code.aborted,
      Code.outOfRange,
      Code.unimplemented,
      Code.internal,
      Code.unavailable,
      Code.dataLoss,
      Code.unauthenticated,
    ],
    initialDelay: Duration.zero,
    maxRetries: 3,
  );

  for (final statusCode in [301, 302, 303, 307, 308]) {
    group('HTTP $statusCode redirect', () {
      test('GET does not follow redirect', () async {
        final servers = await _startServers(statusCode);

        final service = ServiceClient(client: http.Client());
        addTearDown(service.close);

        await expectLater(
          () => service.get(servers.originUrl, retry: retryAllCodes),
          throwsA(
            isA<ServiceException>()
                .having((e) => e.statusCode, 'statusCode', statusCode)
                .having(
                  (e) => e.toString(),
                  'toString()',
                  isNot(contains(servers.targetUrl.toString())),
                ),
          ),
        );
        expect(servers.redirects, 1);
      });

      test('POST does not follow redirect', () async {
        final servers = await _startServers(statusCode);

        final service = ServiceClient(client: http.Client());
        addTearDown(service.close);

        await expectLater(
          () => service.post(
            servers.originUrl,
            body: _TestBody('top-secret'),
            retry: retryAllCodes,
          ),
          throwsA(
            isA<ServiceException>()
                .having((e) => e.statusCode, 'statusCode', statusCode)
                .having(
                  (e) => e.toString(),
                  'toString()',
                  isNot(contains(servers.targetUrl.toString())),
                ),
          ),
        );
        expect(servers.redirects, 1);
      });

      test('streaming GET does not follow redirect', () async {
        final servers = await _startServers(statusCode);

        final service = ServiceClient(client: http.Client());
        addTearDown(service.close);

        await expectLater(
          service
              .getStreaming(
                servers.originUrl,
                enableSse: false,
                retry: retryAllCodes,
              )
              .toList(),
          throwsA(
            isA<ServiceException>()
                .having((e) => e.statusCode, 'statusCode', statusCode)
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

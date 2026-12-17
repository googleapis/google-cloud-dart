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
import 'dart:typed_data';

import 'package:google_cloud_rpc/retry.dart';
import 'package:google_cloud_storage/google_cloud_storage.dart';
import 'package:test/test.dart';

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
/// header that points to the target server. To redirect only some requests,
/// pass [onOriginRequest], which writes the response to each request and calls
/// `redirect` for the requests that the origin server should redirect.
///
/// The target server fails the test if a request reaches it.
///
/// Both servers are closed when the test ends.
Future<_Servers> _startServers(
  int statusCode, {
  void Function(HttpRequest request, void Function() redirect)? onOriginRequest,
}) async {
  final target = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  addTearDown(target.close);
  final origin = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  addTearDown(origin.close);

  final servers = _Servers(
    '${origin.address.address}:${origin.port}',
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
  const fastTransientRetry = ExponentialRetry(
    retryIf: isTransientError,
    initialDelay: Duration.zero,
    maxRetries: 3,
  );

  for (final statusCode in [301, 302, 303, 307, 308]) {
    group('HTTP $statusCode redirect', () {
      test('bucketMetadata does not follow redirect', () async {
        final servers = await _startServers(statusCode);

        final storage = Storage(
          projectId: 'test-project',
          apiEndpoint: servers.originAuthority,
          useAuthWithCustomEndpoint: false,
        );
        addTearDown(storage.close);

        await expectLater(
          () => storage.bucketMetadata('my-bucket', retry: fastTransientRetry),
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

      test('downloadObject does not follow redirect', () async {
        final servers = await _startServers(statusCode);

        final storage = Storage(
          projectId: 'test-project',
          apiEndpoint: servers.originAuthority,
          useAuthWithCustomEndpoint: false,
        );
        addTearDown(storage.close);

        await expectLater(
          () => storage.downloadObject(
            'my-bucket',
            'my-object',
            retry: fastTransientRetry,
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

      test('uploadObject does not follow redirect', () async {
        final servers = await _startServers(statusCode);

        final storage = Storage(
          projectId: 'test-project',
          apiEndpoint: servers.originAuthority,
          useAuthWithCustomEndpoint: false,
        );
        addTearDown(storage.close);

        await expectLater(
          () => storage.uploadObject(
            'my-bucket',
            'my-object',
            utf8.encode('secret payload'),
            retry: fastTransientRetry,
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

      test(
        'uploadObjectFromSink session start does not follow redirect',
        () async {
          final servers = await _startServers(statusCode);

          final storage = Storage(
            projectId: 'test-project',
            apiEndpoint: servers.originAuthority,
            useAuthWithCustomEndpoint: false,
          );
          addTearDown(storage.close);

          final sink = storage.uploadObjectFromSink(
            'my-bucket',
            'my-object',
            retry: fastTransientRetry,
          )..add(utf8.encode('secret payload'));

          await expectLater(
            sink.close,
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
        },
      );
    });
  }

  // 308 is not in this list because a resumable upload session answers a chunk
  // or a status check that does not complete the upload with "308 Resume
  // Incomplete". The last test in this file covers 308.
  //
  // See https://docs.cloud.google.com/storage/docs/performing-resumable-uploads#chunked-upload
  for (final statusCode in [301, 302, 303, 307]) {
    group('HTTP $statusCode redirect during resumable upload', () {
      test('chunk PUT does not follow redirect', () async {
        final servers = await _startServers(
          statusCode,
          onOriginRequest: (request, redirect) {
            if (request.method == 'POST') {
              request.response
                ..statusCode = HttpStatus.ok
                ..headers.set(
                  HttpHeaders.locationHeader,
                  request.requestedUri.resolve('/upload/session').toString(),
                );
            } else {
              redirect();
            }
          },
        );

        final storage = Storage(
          projectId: 'test-project',
          apiEndpoint: servers.originAuthority,
          useAuthWithCustomEndpoint: false,
        );
        addTearDown(storage.close);

        final sink = storage.uploadObjectFromSink(
          'my-bucket',
          'my-object',
          retry: fastTransientRetry,
        )..add(utf8.encode('secret payload'));

        await expectLater(
          sink.close,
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

      test('status check PUT does not follow redirect', () async {
        final servers = await _startServers(
          statusCode,
          onOriginRequest: (request, redirect) {
            if (request.method == 'POST') {
              request.response
                ..statusCode = HttpStatus.ok
                ..headers.set(
                  HttpHeaders.locationHeader,
                  request.requestedUri.resolve('/upload/session').toString(),
                );
            } else if (request.headers.value('content-range') == 'bytes */*') {
              redirect();
            } else {
              // Trigger a transient failure so the retry performs a status
              // check.
              request.response
                ..statusCode = HttpStatus.serviceUnavailable
                ..write('Try again');
            }
          },
        );

        final storage = Storage(
          projectId: 'test-project',
          apiEndpoint: servers.originAuthority,
          useAuthWithCustomEndpoint: false,
        );
        addTearDown(storage.close);

        final sink = storage.uploadObjectFromSink(
          'my-bucket',
          'my-object',
          retry: fastTransientRetry,
        )..add(utf8.encode('secret payload'));

        await expectLater(
          sink.close,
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

  test('resumable upload 308 with self-referencing Location completes without '
      'following redirect', () async {
    final origin = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(origin.close);
    final sessionUrl = Uri.http(
      '${origin.address.address}:${origin.port}',
      '/upload/session',
    );
    const chunkSize = 256 * 1024;
    var putCount = 0;
    origin.listen((request) async {
      await request.drain<void>();
      if (request.method == 'POST') {
        request.response
          ..statusCode = HttpStatus.ok
          ..headers.set(HttpHeaders.locationHeader, sessionUrl.toString());
      } else {
        putCount++;
        if (putCount == 1) {
          request.response
            ..statusCode = HttpStatus.permanentRedirect
            ..headers.set(HttpHeaders.locationHeader, sessionUrl.toString())
            ..headers.set(HttpHeaders.rangeHeader, 'bytes=0-${chunkSize - 1}');
        } else {
          request.response
            ..statusCode = HttpStatus.ok
            ..headers.contentType = ContentType.json
            ..write(jsonEncode({'bucket': 'my-bucket', 'name': 'my-object'}));
        }
      }
      await request.response.close();
    });

    final storage = Storage(
      projectId: 'test-project',
      apiEndpoint: '${origin.address.address}:${origin.port}',
      useAuthWithCustomEndpoint: false,
    );
    addTearDown(storage.close);

    final sink = storage.uploadObjectFromSink(
      'my-bucket',
      'my-object',
      retry: fastTransientRetry,
    );
    await sink.addStream(Stream.value(Uint8List(chunkSize + 10)));
    final metadata = await sink.close();

    expect(metadata.name, 'my-object');
    expect(putCount, 2);
  });
}

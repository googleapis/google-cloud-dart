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

void main() {
  const fastTransientRetry = ExponentialRetry(
    retryIf: isTransientError,
    initialDelay: Duration.zero,
    maxRetries: 3,
  );

  for (final statusCode in [301, 302, 303, 307, 308]) {
    group('HTTP $statusCode redirect', () {
      test('bucketMetadata does not follow redirect', () async {
        var targetHits = 0;
        final target = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(target.close);
        target.listen((request) {
          targetHits++;
          request.response
            ..statusCode = HttpStatus.ok
            ..headers.contentType = ContentType.json
            ..write(jsonEncode({'name': 'my-bucket'}))
            ..close();
        });

        final targetUrl = Uri.http(
          '${target.address.address}:${target.port}',
          '/target',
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

        final storage = Storage(
          projectId: 'test-project',
          apiEndpoint: '${origin.address.address}:${origin.port}',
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
                  isNot(contains(targetUrl.toString())),
                ),
          ),
        );
        expect(originHits, 1);
        expect(targetHits, 0);
      });

      test('downloadObject does not follow redirect', () async {
        var targetHits = 0;
        final target = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(target.close);
        target.listen((request) {
          targetHits++;
          request.response
            ..statusCode = HttpStatus.ok
            ..write('redirected-data')
            ..close();
        });

        final targetUrl = Uri.http(
          '${target.address.address}:${target.port}',
          '/target',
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

        final storage = Storage(
          projectId: 'test-project',
          apiEndpoint: '${origin.address.address}:${origin.port}',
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
                  isNot(contains(targetUrl.toString())),
                ),
          ),
        );
        expect(originHits, 1);
        expect(targetHits, 0);
      });

      test('uploadObject does not follow redirect', () async {
        var targetHits = 0;
        final target = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(target.close);
        target.listen((request) async {
          targetHits++;
          await request.drain<void>();
          request.response
            ..statusCode = HttpStatus.ok
            ..headers.contentType = ContentType.json
            ..write(jsonEncode({'bucket': 'my-bucket', 'name': 'my-object'}));
          await request.response.close();
        });

        final targetUrl = Uri.http(
          '${target.address.address}:${target.port}',
          '/target',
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

        final storage = Storage(
          projectId: 'test-project',
          apiEndpoint: '${origin.address.address}:${origin.port}',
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
                  isNot(contains(targetUrl.toString())),
                ),
          ),
        );
        expect(originHits, 1);
        expect(targetHits, 0);
      });

      test(
        'uploadObjectFromSink session start does not follow redirect',
        () async {
          var targetHits = 0;
          final target = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
          addTearDown(target.close);
          target.listen((request) async {
            targetHits++;
            await request.drain<void>();
            request.response
              ..statusCode = HttpStatus.ok
              ..headers.set(
                HttpHeaders.locationHeader,
                'http://${target.address.address}:${target.port}/session',
              );
            await request.response.close();
          });

          final targetUrl = Uri.http(
            '${target.address.address}:${target.port}',
            '/target',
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
          )..add(utf8.encode('secret payload'));

          await expectLater(
            sink.close,
            throwsA(
              isA<ServiceException>()
                  .having((e) => e.statusCode, 'statusCode', statusCode)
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
        var targetHits = 0;
        final target = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(target.close);
        target.listen((request) async {
          targetHits++;
          await request.drain<void>();
          request.response
            ..statusCode = HttpStatus.ok
            ..headers.contentType = ContentType.json
            ..write(jsonEncode({'bucket': 'my-bucket', 'name': 'my-object'}));
          await request.response.close();
        });

        final targetUrl = Uri.http(
          '${target.address.address}:${target.port}',
          '/target',
        );
        var chunkHits = 0;
        final origin = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(origin.close);
        final sessionUrl = Uri.http(
          '${origin.address.address}:${origin.port}',
          '/upload/session',
        );
        origin.listen((request) async {
          await request.drain<void>();
          if (request.method == 'POST') {
            request.response
              ..statusCode = HttpStatus.ok
              ..headers.set(HttpHeaders.locationHeader, sessionUrl.toString());
          } else {
            chunkHits++;
            request.response
              ..statusCode = statusCode
              ..headers.set(HttpHeaders.locationHeader, targetUrl.toString())
              ..write('Redirected');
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
        )..add(utf8.encode('secret payload'));

        await expectLater(
          sink.close,
          throwsA(
            isA<ServiceException>()
                .having((e) => e.statusCode, 'statusCode', statusCode)
                .having(
                  (e) => e.toString(),
                  'toString()',
                  isNot(contains(targetUrl.toString())),
                ),
          ),
        );
        expect(chunkHits, 1);
        expect(targetHits, 0);
      });

      test('status check PUT does not follow redirect', () async {
        var targetHits = 0;
        final target = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(target.close);
        target.listen((request) async {
          targetHits++;
          await request.drain<void>();
          request.response
            ..statusCode = HttpStatus.ok
            ..headers.contentType = ContentType.json
            ..write(jsonEncode({'bucket': 'my-bucket', 'name': 'my-object'}));
          await request.response.close();
        });

        final targetUrl = Uri.http(
          '${target.address.address}:${target.port}',
          '/target',
        );
        var statusCheckHits = 0;
        final origin = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(origin.close);
        final sessionUrl = Uri.http(
          '${origin.address.address}:${origin.port}',
          '/upload/session',
        );
        origin.listen((request) async {
          await request.drain<void>();
          if (request.method == 'POST') {
            request.response
              ..statusCode = HttpStatus.ok
              ..headers.set(HttpHeaders.locationHeader, sessionUrl.toString());
          } else if (request.headers.value('content-range') == 'bytes */*') {
            statusCheckHits++;
            request.response
              ..statusCode = statusCode
              ..headers.set(HttpHeaders.locationHeader, targetUrl.toString())
              ..write('Redirected');
          } else {
            // Trigger a transient failure so the retry performs a status check.
            request.response
              ..statusCode = HttpStatus.serviceUnavailable
              ..write('Try again');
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
        )..add(utf8.encode('secret payload'));

        await expectLater(
          sink.close,
          throwsA(
            isA<ServiceException>()
                .having((e) => e.statusCode, 'statusCode', statusCode)
                .having(
                  (e) => e.toString(),
                  'toString()',
                  isNot(contains(targetUrl.toString())),
                ),
          ),
        );
        expect(statusCheckHits, 1);
        expect(targetHits, 0);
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

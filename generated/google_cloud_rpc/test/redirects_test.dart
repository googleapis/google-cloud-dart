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
        var targetHits = 0;
        final target = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(target.close);
        target.listen((request) {
          targetHits++;
          request.response
            ..statusCode = HttpStatus.ok
            ..headers.contentType = ContentType.json
            ..write(jsonEncode({'ok': true}))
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

        final service = ServiceClient(client: http.Client());
        addTearDown(service.close);

        final originUrl = Uri.http(
          '${origin.address.address}:${origin.port}',
          '/origin',
        );
        await expectLater(
          () => service.get(originUrl, retry: retryAllCodes),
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

      test('POST does not follow redirect', () async {
        var targetHits = 0;
        final target = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(target.close);
        target.listen((request) {
          targetHits++;
          request.response
            ..statusCode = HttpStatus.ok
            ..headers.contentType = ContentType.json
            ..write(jsonEncode({'ok': true}))
            ..close();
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

        final service = ServiceClient(client: http.Client());
        addTearDown(service.close);

        final originUrl = Uri.http(
          '${origin.address.address}:${origin.port}',
          '/origin',
        );
        await expectLater(
          () => service.post(
            originUrl,
            body: _TestBody('top-secret'),
            retry: retryAllCodes,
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

      test('streaming GET does not follow redirect', () async {
        var targetHits = 0;
        final target = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(target.close);
        target.listen((request) {
          targetHits++;
          request.response
            ..statusCode = HttpStatus.ok
            ..headers.contentType = ContentType.json
            ..write(
              jsonEncode([
                {'ok': true},
              ]),
            )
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

        final service = ServiceClient(client: http.Client());
        addTearDown(service.close);

        final originUrl = Uri.http(
          '${origin.address.address}:${origin.port}',
          '/origin',
        );
        await expectLater(
          service
              .getStreaming(originUrl, enableSse: false, retry: retryAllCodes)
              .toList(),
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
    });
  }
}

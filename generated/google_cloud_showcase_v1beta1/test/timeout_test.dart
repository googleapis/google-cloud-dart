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

/// Tests unary timeout behavior using Showcase's [Echo] and [SequenceService],
/// see:
/// - https://github.com/googleapis/gapic-showcase/blob/main/schema/google/showcase/v1beta1/echo.proto
/// - https://github.com/googleapis/gapic-showcase/blob/main/schema/google/showcase/v1beta1/sequence.proto
@TestOn('vm')
// `setUpAll` builds and installs the Showcase server with `go install`, which
// can take much longer than the default 30s timeout when the Go build cache is
// cold.
@Timeout(Duration(minutes: 5))
library;

import 'dart:async';

import 'package:google_cloud_protobuf/protobuf.dart';
import 'package:google_cloud_rpc/retry.dart';
import 'package:google_cloud_rpc/rpc.dart';
import 'package:google_cloud_showcase_v1beta1/showcase.dart';
import 'package:http/http.dart' as http;
import 'package:test/test.dart';
import 'package:test_utils/insecure_proxy_http_client.dart';

import 'showcase_server.dart';

const _ok = 0;
const _unavailable = 14;

void main() {
  late Echo echoService;
  late SequenceService sequenceService;
  late ShowcaseServer showcaseServer;

  group('unary timeout', () {
    setUpAll(() async {
      showcaseServer = await ShowcaseServer.start();
      echoService = Echo(client: InsecureProxyHttpClient(http.Client()));
      sequenceService = SequenceService(
        client: InsecureProxyHttpClient(http.Client()),
      );
    });

    tearDownAll(() async {
      echoService.close();
      sequenceService.close();
      await showcaseServer.stop();
    });

    test('completes within timeout', () async {
      final response = await echoService.block(
        BlockRequest(
          responseDelay: WktDuration(nanos: 50_000_000),
          success: BlockResponse(content: 'hello'),
        ),
        timeout: const Duration(seconds: 5),
      );
      expect(response.content, 'hello');
    });

    test('throws TimeoutException when request exceeds timeout', () async {
      await expectLater(
        () => echoService.block(
          BlockRequest(
            responseDelay: WktDuration(seconds: 2),
            success: BlockResponse(content: 'too slow'),
          ),
          timeout: const Duration(milliseconds: 100),
        ),
        throwsA(isA<TimeoutException>()),
      );
    });

    test('non-positive timeout throws ArgumentError', () async {
      await expectLater(
        () => echoService.echo(
          EchoRequest(content: 'hello'),
          timeout: Duration.zero,
        ),
        throwsArgumentError,
      );
      await expectLater(
        () => echoService.echo(
          EchoRequest(content: 'hello'),
          timeout: const Duration(milliseconds: -1),
        ),
        throwsArgumentError,
      );
    });

    test('timeout applies to each attempt independently', () async {
      final sequence = await sequenceService.createSequence(
        CreateSequenceRequest(
          sequence: Sequence(
            responses: [
              Sequence_Response(
                status: Status(code: _unavailable),
                delay: WktDuration(nanos: 250_000_000),
              ),
              Sequence_Response(
                status: Status(code: _unavailable),
                delay: WktDuration(nanos: 250_000_000),
              ),
              Sequence_Response(
                status: Status(code: _ok),
                delay: WktDuration(nanos: 250_000_000),
              ),
            ],
          ),
        ),
      );

      // Total delay across the 3 attempts (~750ms) exceeds the 600ms timeout,
      // but each individual attempt (~250ms) completes within 600ms.
      await sequenceService.attemptSequence(
        AttemptSequenceRequest(name: sequence.name),
        retry: const ExponentialRetry.onCodes([
          Code.unavailable,
        ], initialDelay: Duration(milliseconds: 10)),
        timeout: const Duration(milliseconds: 600),
      );

      final report = await sequenceService.getSequenceReport(
        GetSequenceReportRequest(name: '${sequence.name}/sequenceReport'),
      );
      expect(report.attempts.map((a) => a.status?.code), [
        _unavailable,
        _unavailable,
        _ok,
      ]);
    });
  });
}

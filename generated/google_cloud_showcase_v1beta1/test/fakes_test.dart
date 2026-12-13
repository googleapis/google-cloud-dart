// Copyright 2025 Google LLC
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

/// Tests the generated fakes in the Echo service, see:
/// https://github.com/googleapis/gapic-showcase/blob/main/schema/google/showcase/v1beta1/echo.proto
library;

import 'package:google_cloud_longrunning/longrunning.dart';
import 'package:google_cloud_protobuf/protobuf.dart';
import 'package:google_cloud_rpc/retry.dart';
import 'package:google_cloud_showcase_v1beta1/showcase.dart';
import 'package:google_cloud_showcase_v1beta1/testing.dart';
import 'package:test/test.dart';

final class MyFakeEcho extends FakeEcho {
  @override
  Future<EchoResponse> echo(
    EchoRequest request, {
    RetryRunner? retry,
    Duration? timeout,
  }) async => EchoResponse(content: request.content ?? '');
}

void main() async {
  group('generated fakes', () {
    group('subclass', () {
      test('overridden method', () async {
        final service = MyFakeEcho();
        final response = await service.echo(EchoRequest(content: 'Test'));
        expect(response.content, 'Test');
      });

      test('not overridden method', () async {
        final service = MyFakeEcho();
        await expectLater(
          () => service.expand(ExpandRequest(content: 'Test')),
          throwsUnsupportedError,
        );
      });
    });

    group('constructor override', () {
      group('simple method', () {
        test('registered callback', () async {
          final service = FakeEcho(
            echo: (request, {retry, timeout}) async {
              expect(request.content, 'Test');
              expect(retry, isNull);
              expect(timeout, isNull);
              return EchoResponse(content: request.content ?? '');
            },
          );
          final response = await service.echo(EchoRequest(content: 'Test'));
          expect(response.content, 'Test');
        });

        test('registered callback with retry', () async {
          const expectedRetry = ExponentialRetry.onCodes([Code.cancelled]);
          final service = FakeEcho(
            echo: (request, {retry, timeout}) async {
              expect(request.content, 'Test');
              expect(retry, same(expectedRetry));
              expect(timeout, isNull);
              return EchoResponse(content: request.content ?? '');
            },
          );
          final response = await service.echo(
            EchoRequest(content: 'Test'),
            retry: expectedRetry,
          );
          expect(response.content, 'Test');
        });

        test('registered callback with timeout', () async {
          const expectedTimeout = Duration(seconds: 5);
          final service = FakeEcho(
            echo: (request, {retry, timeout}) async {
              expect(request.content, 'Test');
              expect(retry, isNull);
              expect(timeout, expectedTimeout);
              return EchoResponse(content: request.content ?? '');
            },
          );
          final response = await service.echo(
            EchoRequest(content: 'Test'),
            timeout: expectedTimeout,
          );
          expect(response.content, 'Test');
        });

        test('no callback', () async {
          final service = FakeEcho();
          await expectLater(
            () => service.echo(EchoRequest(content: 'Test')),
            throwsUnsupportedError,
          );
        });

        test('after close', () async {
          final service = FakeEcho(
            echo: (request, {retry, timeout}) async =>
                EchoResponse(content: request.content ?? ''),
          )..close();
          await expectLater(
            () => service.echo(EchoRequest(content: 'Test')),
            throwsStateError,
          );
        });
      });

      group('stream response method', () {
        test('registered callback', () async {
          final service = FakeEcho(
            expand: (request, {retry, timeout, streamWaitTimeout}) async* {
              expect(request.content, 'Test');
              expect(retry, isNull);
              expect(timeout, isNull);
              expect(streamWaitTimeout, isNull);
              yield EchoResponse(content: request.content);
            },
          );
          expect(
            service.expand(ExpandRequest(content: 'Test')),
            emitsInOrder([
              isA<EchoResponse>().having((r) => r.content, 'content', 'Test'),
              emitsDone,
            ]),
          );
        });

        test('registered callback with retry', () async {
          const expectedRetry = ExponentialRetry.onCodes([Code.cancelled]);
          final service = FakeEcho(
            expand: (request, {retry, timeout, streamWaitTimeout}) async* {
              expect(request.content, 'Test');
              expect(retry, same(expectedRetry));
              expect(timeout, isNull);
              expect(streamWaitTimeout, isNull);
              yield EchoResponse(content: request.content);
            },
          );
          expect(
            service.expand(
              ExpandRequest(content: 'Test'),
              retry: expectedRetry,
            ),
            emitsInOrder([
              isA<EchoResponse>().having((r) => r.content, 'content', 'Test'),
              emitsDone,
            ]),
          );
        });

        test('registered callback with timeouts', () async {
          const expectedTimeout = Duration(seconds: 5);
          const expectedStreamWaitTimeout = Duration(seconds: 2);
          final service = FakeEcho(
            expand: (request, {retry, timeout, streamWaitTimeout}) async* {
              expect(request.content, 'Test');
              expect(retry, isNull);
              expect(timeout, expectedTimeout);
              expect(streamWaitTimeout, expectedStreamWaitTimeout);
              yield EchoResponse(content: request.content);
            },
          );
          expect(
            service.expand(
              ExpandRequest(content: 'Test'),
              timeout: expectedTimeout,
              streamWaitTimeout: expectedStreamWaitTimeout,
            ),
            emitsInOrder([
              isA<EchoResponse>().having((r) => r.content, 'content', 'Test'),
              emitsDone,
            ]),
          );
        });

        test('no callback', () async {
          final service = FakeEcho();
          await expectLater(
            () => service.expand(ExpandRequest(content: 'Test')),
            throwsUnsupportedError,
          );
        });

        test('after close', () async {
          final service = FakeEcho(
            expand: (request, {retry, timeout, streamWaitTimeout}) async* {
              yield EchoResponse(content: request.content);
            },
          )..close();
          await expectLater(
            () => service.expand(ExpandRequest(content: 'Test')),
            throwsStateError,
          );
        });
      });

      group('long running operations method', () {
        test('registered callback', () async {
          final expectedRequest = WaitRequest();
          final service = FakeEcho(
            wait: (request, {retry, timeout}) async {
              expect(request, same(expectedRequest));
              expect(retry, isNull);
              expect(timeout, isNull);
              return Operation<WaitResponse, WaitMetadata>(
                name: 'operations/123',
                done: true,
                response: WktAny.from(WaitResponse(content: 'Done')),
                operationHelper: OperationHelper(
                  WaitResponse.fromJson,
                  WaitMetadata.fromJson,
                ),
              );
            },
          );
          final operation = await service.wait(expectedRequest);
          expect(operation.name, 'operations/123');
          expect(operation.done, isTrue);
          expect(operation.responseAsMessage?.content, 'Done');
        });

        test('registered callback with retry', () async {
          final expectedRequest = WaitRequest();
          const expectedRetry = ExponentialRetry.onCodes([Code.cancelled]);
          final service = FakeEcho(
            wait: (request, {retry, timeout}) async {
              expect(request, same(expectedRequest));
              expect(retry, same(expectedRetry));
              expect(timeout, isNull);
              return Operation<WaitResponse, WaitMetadata>(
                name: 'operations/123',
                done: true,
                response: WktAny.from(WaitResponse(content: 'Done')),
                operationHelper: OperationHelper(
                  WaitResponse.fromJson,
                  WaitMetadata.fromJson,
                ),
              );
            },
          );
          final operation = await service.wait(
            expectedRequest,
            retry: expectedRetry,
          );
          expect(operation.name, 'operations/123');
          expect(operation.done, isTrue);
          expect(operation.responseAsMessage?.content, 'Done');
        });

        test('registered callback with timeout', () async {
          final expectedRequest = WaitRequest();
          const expectedTimeout = Duration(seconds: 5);
          final service = FakeEcho(
            wait: (request, {retry, timeout}) async {
              expect(request, same(expectedRequest));
              expect(retry, isNull);
              expect(timeout, expectedTimeout);
              return Operation<WaitResponse, WaitMetadata>(
                name: 'operations/123',
                done: true,
                response: WktAny.from(WaitResponse(content: 'Done')),
                operationHelper: OperationHelper(
                  WaitResponse.fromJson,
                  WaitMetadata.fromJson,
                ),
              );
            },
          );
          final operation = await service.wait(
            expectedRequest,
            timeout: expectedTimeout,
          );
          expect(operation.name, 'operations/123');
          expect(operation.done, isTrue);
          expect(operation.responseAsMessage?.content, 'Done');
        });

        test('no callback', () async {
          final service = FakeEcho();
          await expectLater(
            () => service.wait(WaitRequest()),
            throwsUnsupportedError,
          );
        });

        test('after close', () async {
          final service = FakeEcho(
            wait: (request, {retry, timeout}) async =>
                Operation<WaitResponse, WaitMetadata>(),
          )..close();
          await expectLater(
            () => service.wait(WaitRequest()),
            throwsStateError,
          );
        });
      });
    });
  });
}

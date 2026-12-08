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

/// Tests for `ServiceClient`'s async call lifecycle (`_Call` in
/// `lib/service_client.dart`): timeouts, retries, pause/resume, cancellation,
/// and abandoned attempts.
library;

import 'dart:async';
import 'dart:convert';

import 'package:fake_async/fake_async.dart';
import 'package:google_cloud_protobuf/protobuf.dart' show JsonEncodable;
import 'package:google_cloud_rpc/exceptions.dart';
import 'package:google_cloud_rpc/retry.dart';
import 'package:google_cloud_rpc/service_client.dart';
import 'package:http/http.dart';
import 'package:http/testing.dart';
import 'package:meta/meta.dart' show isTest;
import 'package:test/test.dart';

final class _TestPayload extends JsonEncodable {
  final Map<String, Object?> json;
  _TestPayload(this.json);

  @override
  Object? toJson() => json;
}

/// A [Client] whose [send] delegates to a callback that may throw synchronously
/// (unlike [MockClient], which wraps calls in an `async` method).
final class _CallbackClient extends BaseClient {
  final Future<StreamedResponse> Function(BaseRequest request) _onSend;

  _CallbackClient(this._onSend);

  @override
  Future<StreamedResponse> send(BaseRequest request) => _onSend(request);
}

@isTest
void fakeAsyncTest(String description, void Function(FakeAsync async) body) =>
    test(description, () => fakeAsync(body));

TypeMatcher<TimeoutException> _isTimeout(Duration duration, {Object? message}) {
  var matcher = isA<TimeoutException>().having(
    (e) => e.duration,
    'duration',
    duration,
  );
  if (message != null) {
    matcher = matcher.having((e) => e.message, 'message', message);
  }
  return matcher;
}

const _sseHeaders = {'content-type': 'text/event-stream'};
const _jsonHeaders = {'content-type': 'application/json'};
final _sampleUrl = Uri.https('example.org', '/v1/items', {'filter': 'active'});
final _samplePayload = _TestPayload({'hello': 'world'});

void main() {
  group('Parameter Validation and Method Wiring', () {
    for (final method in ['DELETE', 'GET', 'PATCH', 'POST', 'PUT']) {
      Future<Map<String, dynamic>> callUnary(
        ServiceClient s, {
        Duration? timeout,
      }) => switch (method) {
        'DELETE' => s.delete(_sampleUrl, timeout: timeout),
        'GET' => s.get(_sampleUrl, timeout: timeout),
        'PATCH' => s.patch(_sampleUrl, body: _samplePayload, timeout: timeout),
        'POST' => s.post(_sampleUrl, body: _samplePayload, timeout: timeout),
        'PUT' => s.put(_sampleUrl, body: _samplePayload, timeout: timeout),
        _ => throw ArgumentError(method),
      };

      fakeAsyncTest('unary $method validates and forwards timeout', (async) {
        var requests = 0;
        final service = ServiceClient(
          client: MockClient((_) {
            ++requests;
            return Completer<Response>().future;
          }),
        );

        for (final invalid in [
          Duration.zero,
          const Duration(microseconds: -1),
        ]) {
          expect(
            () => callUnary(service, timeout: invalid),
            throwsA(
              isA<ArgumentError>().having((e) => e.name, 'name', 'timeout'),
            ),
          );
        }
        expect(requests, 0);

        expect(
          callUnary(service, timeout: const Duration(milliseconds: 100)),
          throwsA(_isTimeout(const Duration(milliseconds: 100))),
        );
        async.elapse(const Duration(milliseconds: 100));
        expect(requests, 1);
        expect(async.pendingTimersDebugString, isEmpty);
      });

      Stream<Map<String, dynamic>> callStreaming(
        ServiceClient s, {
        Duration? timeout,
        Duration? wait,
      }) => switch (method) {
        'DELETE' => s.deleteStreaming(
          _sampleUrl,
          enableSse: true,
          timeout: timeout,
          streamWaitTimeout: wait,
        ),
        'GET' => s.getStreaming(
          _sampleUrl,
          enableSse: true,
          timeout: timeout,
          streamWaitTimeout: wait,
        ),
        'PATCH' => s.patchStreaming(
          _sampleUrl,
          enableSse: true,
          body: _samplePayload,
          timeout: timeout,
          streamWaitTimeout: wait,
        ),
        'POST' => s.postStreaming(
          _sampleUrl,
          enableSse: true,
          body: _samplePayload,
          timeout: timeout,
          streamWaitTimeout: wait,
        ),
        'PUT' => s.putStreaming(
          _sampleUrl,
          enableSse: true,
          body: _samplePayload,
          timeout: timeout,
          streamWaitTimeout: wait,
        ),
        _ => throw ArgumentError(method),
      };

      fakeAsyncTest('streaming $method validates and forwards timeout and '
          'streamWaitTimeout', (async) {
        var requests = 0;
        final service = ServiceClient(
          client: MockClient((_) {
            ++requests;
            return Completer<Response>().future;
          }),
        );

        for (final invalid in [
          Duration.zero,
          const Duration(microseconds: -1),
        ]) {
          expect(
            () => callStreaming(service, timeout: invalid),
            throwsA(
              isA<ArgumentError>().having((e) => e.name, 'name', 'timeout'),
            ),
          );
          expect(
            () => callStreaming(service, wait: invalid),
            throwsA(
              isA<ArgumentError>().having(
                (e) => e.name,
                'name',
                'streamWaitTimeout',
              ),
            ),
          );
        }
        expect(requests, 0);

        // Test both directions so swapping `timeout` and `streamWaitTimeout`
        // in a wrapper would fail.
        expect(
          callStreaming(
            service,
            timeout: const Duration(milliseconds: 40),
            wait: const Duration(milliseconds: 100),
          ),
          emitsInOrder([
            emitsError(_isTimeout(const Duration(milliseconds: 40))),
            emitsDone,
          ]),
        );
        expect(
          callStreaming(
            service,
            timeout: const Duration(milliseconds: 100),
            wait: const Duration(milliseconds: 40),
          ),
          emitsInOrder([
            emitsError(_isTimeout(const Duration(milliseconds: 40))),
            emitsDone,
          ]),
        );
        async.elapse(const Duration(milliseconds: 40));
        expect(requests, 2);
        expect(async.pendingTimersDebugString, isEmpty);
      });
    }

    fakeAsyncTest('concurrent requests on the same ServiceClient have '
        'independent timeouts', (async) {
      var fastCancelled = false;
      final fastBody = StreamController<List<int>>(
        onCancel: () => fastCancelled = true,
      );
      final slowBody = StreamController<List<int>>();

      final service = ServiceClient(
        client: MockClient.streaming((request, _) async {
          final isFast = request.url.path.endsWith('/fast');
          return StreamedResponse(
            isFast ? fastBody.stream : slowBody.stream,
            200,
            headers: _sseHeaders,
          );
        }),
      );

      Object? fastError;
      service
          .getStreaming(
            Uri.https('example.org', '/fast'),
            enableSse: true,
            streamWaitTimeout: const Duration(milliseconds: 20),
          )
          .listen((_) {}, onError: (Object e) => fastError = e);

      final slowEvents = <Map<String, dynamic>>[];
      var slowDone = false;
      service
          .getStreaming(
            Uri.https('example.org', '/slow'),
            enableSse: true,
            timeout: const Duration(milliseconds: 100),
            streamWaitTimeout: const Duration(milliseconds: 50),
          )
          .listen(slowEvents.add, onDone: () => slowDone = true);

      async.elapse(const Duration(milliseconds: 20));
      expect(fastError, _isTimeout(const Duration(milliseconds: 20)));
      expect(fastCancelled, isTrue);

      slowBody.add(utf8.encode('data: {"id":1}\n'));
      async.elapse(const Duration(milliseconds: 40));
      slowBody.add(utf8.encode('data: {"id":2}\n'));
      unawaited(slowBody.close());
      async.flushMicrotasks();

      expect(slowEvents, [
        {'id': 1},
        {'id': 2},
      ]);
      expect(slowDone, isTrue);
      expect(async.pendingTimersDebugString, isEmpty);
    });
  });

  // ---------------------------------------------------------------------------
  // 2. State × Event transition tests (see state_machine.svg).
  // ---------------------------------------------------------------------------
  group('Waiting for Listen', () {
    fakeAsyncTest('elapsing time before listen sends nothing and starts '
        'no timers', (async) {
      var sent = 0;
      ServiceClient(
        client: MockClient((_) async {
          ++sent;
          return Response('data: {"ok":1}\n', 200, headers: _sseHeaders);
        }),
      ).getStreaming(
        _sampleUrl,
        enableSse: true,
        timeout: const Duration(milliseconds: 100),
        streamWaitTimeout: const Duration(milliseconds: 40),
      );

      async.elapse(const Duration(seconds: 1));
      expect(sent, 0);
      expect(async.pendingTimersDebugString, isEmpty);
    });

    fakeAsyncTest('listening after waiting longer than timeout starts a fresh '
        'attempt', (async) {
      var sent = 0;
      final service = ServiceClient(
        client: MockClient((_) async {
          ++sent;
          await Future<void>.delayed(const Duration(milliseconds: 39));
          return Response('data: {"ok":1}\n', 200, headers: _sseHeaders);
        }),
      );

      final stream = service.getStreaming(
        _sampleUrl,
        enableSse: true,
        timeout: const Duration(milliseconds: 100),
        streamWaitTimeout: const Duration(milliseconds: 40),
      );

      async.elapse(const Duration(seconds: 1));

      expect(
        stream.toList(),
        completion([
          {'ok': 1},
        ]),
      );
      async.elapse(const Duration(milliseconds: 39));
      expect(sent, 1);
      expect(async.pendingTimersDebugString, isEmpty);
    });
  });

  group('Awaiting Headers', () {
    fakeAsyncTest('unary succeeds before timeout', (async) {
      final service = ServiceClient(
        client: MockClient((_) async {
          await Future<void>.delayed(const Duration(milliseconds: 99));
          return Response('{"ok":true}', 200);
        }),
      );

      expect(
        service.get(_sampleUrl, timeout: const Duration(milliseconds: 100)),
        completion({'ok': true}),
      );
      async.elapse(const Duration(milliseconds: 99));
      expect(async.pendingTimersDebugString, isEmpty);
    });

    fakeAsyncTest(
      'unary times out at exact timeout when headers never arrive',
      (async) {
        final service = ServiceClient(
          client: MockClient((_) => Completer<Response>().future),
        );

        Object? error;
        Duration? errorAt;
        unawaited(
          service
              .get(_sampleUrl, timeout: const Duration(milliseconds: 100))
              .catchError((Object e) {
                error = e;
                errorAt = async.elapsed;
                return <String, dynamic>{};
              }),
        );

        async.elapse(const Duration(milliseconds: 99));
        expect(error, isNull);

        async.elapse(const Duration(milliseconds: 1));
        expect(
          error,
          _isTimeout(
            const Duration(milliseconds: 100),
            message: allOf(
              contains('$_sampleUrl'),
              contains('did not return any data'),
            ),
          ),
        );
        expect(errorAt, const Duration(milliseconds: 100));
        expect(async.pendingTimersDebugString, isEmpty);
      },
    );

    fakeAsyncTest('streaming header stall uses the shorter of timeout and '
        'streamWaitTimeout', (async) {
      final service = ServiceClient(
        client: MockClient((_) => Completer<Response>().future),
      );

      const long = Duration(milliseconds: 100);
      const short = Duration(milliseconds: 40);
      for (final (reqTimeout, waitTimeout, expected) in [
        (long, null, long),
        (null, short, short),
        (long, short, short),
        (short, long, short),
        (short, short, short),
      ]) {
        final received = <Object>[];
        var done = false;
        final start = async.elapsed;
        Duration? errorAt;
        service
            .getStreaming(
              _sampleUrl,
              enableSse: true,
              timeout: reqTimeout,
              streamWaitTimeout: waitTimeout,
            )
            .listen(
              received.add,
              onError: (Object e) {
                received.add(e);
                errorAt = async.elapsed - start;
              },
              onDone: () => done = true,
            );

        async.elapse(expected - const Duration(milliseconds: 1));
        expect(received, isEmpty);

        async.elapse(const Duration(milliseconds: 1));
        expect(received, [
          _isTimeout(
            expected,
            message: allOf(
              contains('$_sampleUrl'),
              contains('did not return any data'),
            ),
          ),
        ]);
        expect(errorAt, expected);
        expect(done, isTrue);
        expect(async.pendingTimersDebugString, isEmpty);
      }
    });

    fakeAsyncTest('headers reset streamWaitTimeout so headers and first event '
        'each get a full wait', (async) {
      final body = StreamController<List<int>>();
      final service = ServiceClient(
        client: MockClient.streaming((_, _) async {
          await Future<void>.delayed(const Duration(milliseconds: 35));
          return StreamedResponse(body.stream, 200, headers: _sseHeaders);
        }),
      );

      expect(
        service
            .getStreaming(
              _sampleUrl,
              enableSse: true,
              streamWaitTimeout: const Duration(milliseconds: 40),
            )
            .toList(),
        completion([
          {'seq': 1},
        ]),
      );

      // 35ms for headers (< 40ms), then 35ms for the first event
      // (70ms total > 40ms).
      async.elapse(const Duration(milliseconds: 70));
      body.add(utf8.encode('data: {"seq":1}\n'));
      unawaited(body.close());
      async.flushMicrotasks();
      expect(async.pendingTimersDebugString, isEmpty);
    });

    fakeAsyncTest('client.send() retries synchronous Exception', (async) {
      var attempts = 0;
      final service = ServiceClient(
        client: _CallbackClient((_) {
          if (++attempts == 1) {
            throw ClientException('sync transport failure');
          }
          return Future.value(
            StreamedResponse(Stream.value(utf8.encode('{"ok":true}')), 200),
          );
        }),
      );

      expect(
        service.get(
          _sampleUrl,
          timeout: const Duration(milliseconds: 100),
          retry: const NoDelayRetry.onCodes([Code.unavailable]),
        ),
        completion({'ok': true}),
      );
      async.elapse(Duration.zero);
      expect(attempts, 2);
      expect(async.pendingTimersDebugString, isEmpty);
    });

    fakeAsyncTest('client.send() retries asynchronous Exception', (async) {
      var attempts = 0;
      final service = ServiceClient(
        client: _CallbackClient((_) {
          if (++attempts == 1) {
            return Future.error(ClientException('async transport failure'));
          }
          return Future.value(
            StreamedResponse(Stream.value(utf8.encode('{"ok":true}')), 200),
          );
        }),
      );

      expect(
        service.get(
          _sampleUrl,
          timeout: const Duration(milliseconds: 100),
          retry: const NoDelayRetry.onCodes([Code.unavailable]),
        ),
        completion({'ok': true}),
      );
      async.elapse(Duration.zero);
      expect(attempts, 2);
      expect(async.pendingTimersDebugString, isEmpty);
    });

    fakeAsyncTest('client.send() does not retry synchronous Error', (async) {
      var attempts = 0;
      final service = ServiceClient(
        client: _CallbackClient((_) {
          ++attempts;
          throw StateError('sync client bug');
        }),
      );

      expect(
        service.get(
          _sampleUrl,
          timeout: const Duration(milliseconds: 100),
          retry: NoDelayRetry(retryIf: (_) => true, maxRetries: 3),
        ),
        throwsStateError,
      );
      async.elapse(Duration.zero);
      expect(attempts, 1);
      expect(async.pendingTimersDebugString, isEmpty);
    });

    fakeAsyncTest('client.send() does not retry asynchronous Error', (async) {
      var attempts = 0;
      final service = ServiceClient(
        client: _CallbackClient((_) {
          ++attempts;
          return Future.error(StateError('async client bug'));
        }),
      );

      expect(
        service.get(
          _sampleUrl,
          timeout: const Duration(milliseconds: 100),
          retry: NoDelayRetry(retryIf: (_) => true, maxRetries: 3),
        ),
        throwsStateError,
      );
      async.elapse(Duration.zero);
      expect(attempts, 1);
      expect(async.pendingTimersDebugString, isEmpty);
    });

    fakeAsyncTest('2xx streaming with unsupported MIME type cancels response '
        'and clears timers', (async) {
      var badCancelled = false;
      final service = ServiceClient(
        client: MockClient.streaming(
          (_, _) async => StreamedResponse(
            StreamController<List<int>>(onCancel: () => badCancelled = true)
                .stream,
            200,
            headers: {'content-type': 'text/plain'},
          ),
        ),
      );

      expect(
        service.getStreaming(
          _sampleUrl,
          enableSse: true,
          timeout: const Duration(milliseconds: 100),
          streamWaitTimeout: const Duration(milliseconds: 40),
        ),
        emitsInOrder([emitsError(isA<ServiceException>()), emitsDone]),
      );
      async.flushMicrotasks();
      expect(badCancelled, isTrue);
      expect(async.pendingTimersDebugString, isEmpty);
    });

    fakeAsyncTest('2xx streaming with unsupported MIME type cancels response '
        'and retries', (async) {
      var attempts = 0;
      var badCancelled = false;
      final service = ServiceClient(
        client: MockClient.streaming((_, _) async {
          if (++attempts == 1) {
            return StreamedResponse(
              StreamController<List<int>>(onCancel: () => badCancelled = true)
                  .stream,
              200,
              headers: {'content-type': 'text/plain'},
            );
          }
          return StreamedResponse(
            Stream.value(utf8.encode('data: {"ok":true}\n')),
            200,
            headers: _sseHeaders,
          );
        }),
      );

      expect(
        service
            .getStreaming(
              _sampleUrl,
              enableSse: true,
              timeout: const Duration(milliseconds: 100),
              streamWaitTimeout: const Duration(milliseconds: 40),
              retry: NoDelayRetry(
                retryIf: (e) => e is ServiceException,
                maxRetries: 1,
              ),
            )
            .toList(),
        completion([
          {'ok': true},
        ]),
      );
      async.elapse(Duration.zero);
      expect(attempts, 2);
      expect(badCancelled, isTrue);
      expect(async.pendingTimersDebugString, isEmpty);
    });

    fakeAsyncTest('pausing in Awaiting Headers stops streamWaitTimeout and '
        'pauses the body if headers arrive before resume', (async) {
      final responseCompleter = Completer<StreamedResponse>();
      var responsePaused = false;
      final body = StreamController<List<int>>(
        onPause: () => responsePaused = true,
        onResume: () => responsePaused = false,
      );
      final service = ServiceClient(
        client: MockClient.streaming((_, _) => responseCompleter.future),
      );

      final received = <Object>[];
      var done = false;
      final sub =
          service
              .getStreaming(
                _sampleUrl,
                enableSse: true,
                streamWaitTimeout: const Duration(milliseconds: 40),
              )
              .listen(
                received.add,
                onError: received.add,
                onDone: () => done = true,
              )
            ..pause();

      // Elapse well past streamWaitTimeout while still waiting for headers.
      async.elapse(const Duration(milliseconds: 160));
      expect(received, isEmpty);

      // Headers arrive while STILL paused -> `_listen` pauses the response
      // stream immediately and does not start `_stallTimer`.
      responseCompleter.complete(
        StreamedResponse(body.stream, 200, headers: _sseHeaders),
      );
      async.elapse(const Duration(milliseconds: 160));
      expect(responsePaused, isTrue);
      expect(received, isEmpty);

      // Resume -> response stream resumes, event arrives promptly, completes
      // cleanly.
      sub.resume();
      async.flushMicrotasks();
      expect(responsePaused, isFalse);

      body.add(utf8.encode('data: {"ok":true}\n'));
      unawaited(body.close());
      async.flushMicrotasks();
      expect(received, [
        {'ok': true},
      ]);
      expect(done, isTrue);
      expect(async.pendingTimersDebugString, isEmpty);
    });

    fakeAsyncTest('timeout DOES count time spent paused in Awaiting Headers', (
      async,
    ) {
      var lateCancelled = false;
      final responseCompleter = Completer<StreamedResponse>();
      final service = ServiceClient(
        client: MockClient.streaming((_, _) => responseCompleter.future),
      );

      final received = <Object>[];
      var done = false;
      final sub =
          service
              .getStreaming(
                _sampleUrl,
                enableSse: true,
                timeout: const Duration(milliseconds: 100),
              )
              .listen(
                received.add,
                onError: received.add,
                onDone: () => done = true,
              )
            ..pause();

      async.elapse(const Duration(milliseconds: 100));
      responseCompleter.complete(
        StreamedResponse(
          StreamController<List<int>>(onCancel: () => lateCancelled = true)
              .stream,
          200,
          headers: _sseHeaders,
        ),
      );
      async.flushMicrotasks();
      expect(lateCancelled, isTrue);

      sub.resume();
      async.flushMicrotasks();
      expect(received, [_isTimeout(const Duration(milliseconds: 100))]);
      expect(done, isTrue);
      expect(async.pendingTimersDebugString, isEmpty);
    });

    fakeAsyncTest('cancelling while waiting for the response stops retrying', (
      async,
    ) {
      var requests = 0;
      final service = ServiceClient(
        client: MockClient((request) {
          ++requests;
          return Completer<Response>().future;
        }),
      );

      final subscription = service
          .getStreaming(
            _sampleUrl,
            enableSse: true,
            timeout: const Duration(milliseconds: 100),
            retry: const ExponentialRetry.onCodes([Code.deadlineExceeded]),
          )
          .listen(neverCalled);
      // Let the first attempt send its request.
      async.flushMicrotasks();

      // The waiting attempt would time out and be retried, but nobody is
      // listening, so `cancel` doesn't report its failure.
      unawaited(subscription.cancel());
      async.elapse(const Duration(milliseconds: 100));
      expect(requests, 1, reason: 'there should be no more attempts');
      expect(
        async.pendingTimersDebugString,
        isEmpty,
        reason: '`ExponentialRetry` should not have scheduled a retry',
      );
    });
  });

  group('Buffering Body', () {
    fakeAsyncTest('unary timeout includes header wait and fires even while '
        'body bytes keep arriving', (async) {
      var cancelled = false;
      late final Timer chunkTimer;
      final body = StreamController<List<int>>(
        onCancel: () {
          cancelled = true;
          chunkTimer.cancel();
        },
      );
      final service = ServiceClient(
        client: MockClient.streaming((_, _) async {
          await Future<void>.delayed(const Duration(milliseconds: 40));
          body.add(utf8.encode('{"a":"'));
          chunkTimer = Timer.periodic(
            const Duration(milliseconds: 15),
            (_) => body.add(utf8.encode('x')),
          );
          return StreamedResponse(body.stream, 200);
        }),
      );

      Object? error;
      Duration? errorAt;
      unawaited(
        service
            .get(_sampleUrl, timeout: const Duration(milliseconds: 100))
            .catchError((Object e) {
              error = e;
              errorAt = async.elapsed;
              return <String, dynamic>{};
            }),
      );

      async.elapse(const Duration(milliseconds: 99));
      expect(error, isNull);
      expect(cancelled, isFalse);

      async.elapse(const Duration(milliseconds: 1));
      expect(
        error,
        _isTimeout(
          const Duration(milliseconds: 100),
          message: contains('did not complete'),
        ),
      );
      expect(errorAt, const Duration(milliseconds: 100));
      expect(cancelled, isTrue);
      expect(async.pendingTimersDebugString, isEmpty);
    });

    fakeAsyncTest('unary times out when error response body stalls and '
        'cancels response', (async) {
      var cancelled = false;
      final body = StreamController<List<int>>(onCancel: () => cancelled = true)
        ..add(utf8.encode('{"error":'));
      final service = ServiceClient(
        client: MockClient.streaming((_, _) async {
          await Future<void>.delayed(const Duration(milliseconds: 50));
          return StreamedResponse(body.stream, 503);
        }),
      );

      expect(
        service.get(_sampleUrl, timeout: const Duration(milliseconds: 100)),
        throwsA(
          _isTimeout(const Duration(milliseconds: 100)).having(
            (_) => async.elapsed,
            'elapsed',
            const Duration(milliseconds: 100),
          ),
        ),
      );
      async.elapse(const Duration(milliseconds: 100));
      expect(cancelled, isTrue);
      expect(async.pendingTimersDebugString, isEmpty);
    });

    fakeAsyncTest('streamWaitTimeout allows slow chunked JSON list and error '
        'bodies as long as each chunk arrives in time', (async) {
      // JSON list: 3 chunks × 25ms = 75ms (> 40ms waitTimeout).
      final jsonBody = StreamController<List<int>>();
      final jsonService = ServiceClient(
        client: MockClient.streaming(
          (_, _) async =>
              StreamedResponse(jsonBody.stream, 200, headers: _jsonHeaders),
        ),
      );
      expect(
        jsonService
            .getStreaming(
              _sampleUrl,
              enableSse: false,
              streamWaitTimeout: const Duration(milliseconds: 40),
            )
            .toList(),
        completion([
          {'a': 1},
          {'a': 2},
        ]),
      );
      for (final chunk in ['[{"a":1},', '{"a":2}', ']']) {
        async.elapse(const Duration(milliseconds: 25));
        jsonBody.add(utf8.encode(chunk));
      }
      unawaited(jsonBody.close());
      async.flushMicrotasks();

      // Error body: 3 chunks × 25ms = 75ms (> 40ms waitTimeout).
      final errBody = StreamController<List<int>>();
      final errService = ServiceClient(
        client: MockClient.streaming(
          (_, _) async => StreamedResponse(errBody.stream, 400),
        ),
      );
      expect(
        errService.getStreaming(
          _sampleUrl,
          enableSse: true,
          streamWaitTimeout: const Duration(milliseconds: 40),
        ),
        emitsInOrder([
          emitsError(
            isA<BadRequestException>().having(
              (e) => e.message,
              'message',
              'the whole body',
            ),
          ),
          emitsDone,
        ]),
      );
      for (final chunk in ['the ', 'whole ', 'body']) {
        async.elapse(const Duration(milliseconds: 25));
        errBody.add(utf8.encode(chunk));
      }
      unawaited(errBody.close());
      async.flushMicrotasks();
      expect(async.pendingTimersDebugString, isEmpty);
    });

    fakeAsyncTest('empty 0-byte chunks do not reset streamWaitTimeout on '
        'JSON list or error bodies', (async) {
      for (final (status, headers) in [
        (200, _jsonHeaders),
        (503, const <String, String>{}),
      ]) {
        var cancelled = false;
        late final Timer emptyTimer;
        final body = StreamController<List<int>>(
          onCancel: () {
            cancelled = true;
            emptyTimer.cancel();
          },
        )..add(utf8.encode('['));
        emptyTimer = Timer.periodic(
          const Duration(milliseconds: 8),
          (_) => body.add(Uint8List(0)),
        );

        final service = ServiceClient(
          client: MockClient.streaming(
            (_, _) async =>
                StreamedResponse(body.stream, status, headers: headers),
          ),
        );

        final received = <Object>[];
        service
            .getStreaming(
              _sampleUrl,
              enableSse: false,
              streamWaitTimeout: const Duration(milliseconds: 40),
            )
            .listen(received.add, onError: received.add);

        async.elapse(const Duration(milliseconds: 40));
        expect(received, [
          _isTimeout(
            const Duration(milliseconds: 40),
            message: contains('No data received'),
          ),
        ]);
        expect(cancelled, isTrue);
        expect(async.pendingTimersDebugString, isEmpty);
      }
    });

    fakeAsyncTest('JSON list body stalling for streamWaitTimeout is cancelled '
        'and retried', (async) {
      var attempts = 0;
      var firstCancelled = false;
      final service = ServiceClient(
        client: MockClient.streaming((_, _) async {
          if (++attempts == 1) {
            final body = StreamController<List<int>>(
              onCancel: () => firstCancelled = true,
            )..add(utf8.encode('['));
            return StreamedResponse(body.stream, 200, headers: _jsonHeaders);
          }
          return StreamedResponse(
            Stream.value(utf8.encode('[{"ok":true}]')),
            200,
            headers: _jsonHeaders,
          );
        }),
      );

      expect(
        service
            .getStreaming(
              _sampleUrl,
              enableSse: false,
              streamWaitTimeout: const Duration(milliseconds: 40),
              retry: const NoDelayRetry.onCodes([Code.deadlineExceeded]),
            )
            .toList(),
        completion([
          {'ok': true},
        ]),
      );

      async.elapse(const Duration(milliseconds: 40));
      expect(attempts, 2);
      expect(firstCancelled, isTrue);
      expect(async.pendingTimersDebugString, isEmpty);
    });

    fakeAsyncTest('JSON list body exceeding timeout is cancelled and retried', (
      async,
    ) {
      var attempts = 0;
      var firstCancelled = false;
      late final Timer chunkTimer;
      final service = ServiceClient(
        client: MockClient.streaming((_, _) async {
          if (++attempts == 1) {
            final body = StreamController<List<int>>(
              onCancel: () {
                firstCancelled = true;
                chunkTimer.cancel();
              },
            )..add(utf8.encode('['));
            chunkTimer = Timer.periodic(
              const Duration(milliseconds: 20),
              (_) => body.add(utf8.encode('{"x":1},')),
            );
            return StreamedResponse(body.stream, 200, headers: _jsonHeaders);
          }
          return StreamedResponse(
            Stream.value(utf8.encode('[{"ok":true}]')),
            200,
            headers: _jsonHeaders,
          );
        }),
      );

      expect(
        service
            .getStreaming(
              _sampleUrl,
              enableSse: false,
              timeout: const Duration(milliseconds: 100),
              streamWaitTimeout: const Duration(milliseconds: 40),
              retry: const NoDelayRetry.onCodes([Code.deadlineExceeded]),
            )
            .toList(),
        completion([
          {'ok': true},
        ]),
      );

      async.elapse(const Duration(milliseconds: 100));
      expect(attempts, 2);
      expect(firstCancelled, isTrue);
      expect(async.pendingTimersDebugString, isEmpty);
    });

    fakeAsyncTest('error body stalling for streamWaitTimeout is cancelled and '
        'retried', (async) {
      var attempts = 0;
      var firstCancelled = false;
      final service = ServiceClient(
        client: MockClient.streaming((_, _) async {
          if (++attempts == 1) {
            final body = StreamController<List<int>>(
              onCancel: () => firstCancelled = true,
            )..add(utf8.encode('{"error":'));
            return StreamedResponse(body.stream, 503);
          }
          return StreamedResponse(
            Stream.value(utf8.encode('[{"ok":true}]')),
            200,
            headers: _jsonHeaders,
          );
        }),
      );

      expect(
        service
            .getStreaming(
              _sampleUrl,
              enableSse: false,
              streamWaitTimeout: const Duration(milliseconds: 40),
              retry: const NoDelayRetry.onCodes([Code.deadlineExceeded]),
            )
            .toList(),
        completion([
          {'ok': true},
        ]),
      );

      async.elapse(const Duration(milliseconds: 40));
      expect(attempts, 2);
      expect(firstCancelled, isTrue);
      expect(async.pendingTimersDebugString, isEmpty);
    });

    fakeAsyncTest('body decode FormatException is retried when retryable', (
      async,
    ) {
      var attempts = 0;
      final service = ServiceClient(
        client: MockClient((_) async {
          if (++attempts == 1) {
            return Response('{not json', 200, headers: _jsonHeaders);
          }
          return Response('[{"ok":true}]', 200, headers: _jsonHeaders);
        }),
      );

      expect(
        service
            .getStreaming(
              _sampleUrl,
              enableSse: false,
              timeout: const Duration(milliseconds: 100),
              streamWaitTimeout: const Duration(milliseconds: 40),
              retry: NoDelayRetry(
                retryIf: (e) => e is FormatException,
                maxRetries: 1,
              ),
            )
            .toList(),
        completion([
          {'ok': true},
        ]),
      );
      async.elapse(Duration.zero);
      expect(attempts, 2);
      expect(async.pendingTimersDebugString, isEmpty);
    });

    fakeAsyncTest('pausing while reading a JSON list stops streamWaitTimeout '
        'and resuming restarts it', (async) {
      final body = StreamController<List<int>>();
      final service = ServiceClient(
        client: MockClient.streaming(
          (_, _) async =>
              StreamedResponse(body.stream, 200, headers: _jsonHeaders),
        ),
      );

      final received = <Object>[];
      var done = false;
      final sub = service
          .getStreaming(
            _sampleUrl,
            enableSse: false,
            streamWaitTimeout: const Duration(milliseconds: 40),
          )
          .listen(
            received.add,
            onError: received.add,
            onDone: () => done = true,
          );

      async.elapse(const Duration(milliseconds: 10));
      body.add(utf8.encode('[{"ok":'));
      async.flushMicrotasks();

      // Pause for 5x streamWaitTimeout: must not time out.
      sub.pause();
      async.elapse(const Duration(milliseconds: 200));
      expect(received, isEmpty);

      // Resume: finish within streamWaitTimeout succeeds.
      sub.resume();
      async.elapse(const Duration(milliseconds: 15));
      body.add(utf8.encode('true}]'));
      unawaited(body.close());
      async.flushMicrotasks();

      expect(received, [
        {'ok': true},
      ]);
      expect(done, isTrue);
      expect(async.pendingTimersDebugString, isEmpty);
    });

    fakeAsyncTest('cancelling while reading JSON list or error body clears '
        'active timeout timers', (async) {
      for (final (status, headers) in [
        (200, _jsonHeaders),
        (503, const <String, String>{}),
      ]) {
        var cancelled = false;
        final body = StreamController<List<int>>(
          onCancel: () => cancelled = true,
        )..add(utf8.encode('[{"a":'));
        final service = ServiceClient(
          client: MockClient.streaming(
            (_, _) async =>
                StreamedResponse(body.stream, status, headers: headers),
          ),
        );

        final sub = service
            .getStreaming(
              _sampleUrl,
              enableSse: false,
              timeout: const Duration(milliseconds: 100),
              streamWaitTimeout: const Duration(milliseconds: 40),
            )
            .listen((_) {});

        async.elapse(const Duration(milliseconds: 10));
        expect(cancelled, isFalse);

        unawaited(sub.cancel());
        async.flushMicrotasks();
        expect(cancelled, isTrue);
        expect(async.pendingTimersDebugString, isEmpty);
      }
    });

    test(
      'cancel() does not complete until response stream onCancel() finishes',
      () async {
        final reading = Completer<void>();
        final finishCancel = Completer<void>();
        var cancelStarted = false;
        var cancelCompleted = false;
        final jsonList = StreamController<List<int>>(
          onListen: reading.complete,
          onCancel: () {
            cancelStarted = true;
            return finishCancel.future;
          },
        )..add(utf8.encode('[{"fruit":"apple"},'));
        final service = ServiceClient(
          client: MockClient.streaming(
            (request, body) async =>
                StreamedResponse(jsonList.stream, 200, headers: _jsonHeaders),
          ),
        );

        final subscription = service
            .getStreaming(_sampleUrl, enableSse: false)
            .listen(neverCalled);
        await reading.future;
        final cancelling = subscription.cancel().then((_) {
          cancelCompleted = true;
        });
        expect(
          cancelStarted,
          isTrue,
          reason: 'the response should be cancelled',
        );
        await pumpEventQueue();
        expect(
          cancelCompleted,
          isFalse,
          reason: '`cancel()` should wait for response cancellation to finish',
        );
        finishCancel.complete();
        await cancelling;
        expect(cancelCompleted, isTrue);
      },
    );

    test('forwards errors from cancelling a JSON list response', () async {
      final reading = Completer<void>();
      final body = StreamController<List<int>>(
        onListen: reading.complete,
        onCancel: () => Future<void>.error(ClientException('cancel failed')),
      )..add(utf8.encode('[{"fruit":"apple"},'));
      final service = ServiceClient(
        client: MockClient.streaming(
          (request, _) async =>
              StreamedResponse(body.stream, 200, headers: _jsonHeaders),
        ),
      );

      final subscription = service
          .getStreaming(_sampleUrl, enableSse: false)
          .listen(neverCalled);
      await reading.future;
      await pumpEventQueue();

      await expectLater(
        subscription.cancel(),
        throwsA(
          isA<ClientException>().having(
            (e) => e.message,
            'message',
            'cancel failed',
          ),
        ),
      );
    });
  });

  group('Streaming SSE', () {
    fakeAsyncTest('allows an empty SSE response and cleans up timers', (async) {
      final service = ServiceClient(
        client: MockClient.streaming(
          (_, _) async => StreamedResponse(
            const Stream<List<int>>.empty(),
            200,
            headers: _sseHeaders,
          ),
        ),
      );

      expect(
        service
            .getStreaming(
              _sampleUrl,
              enableSse: true,
              timeout: const Duration(milliseconds: 100),
              streamWaitTimeout: const Duration(milliseconds: 40),
            )
            .toList(),
        completion(isEmpty),
      );
      async.flushMicrotasks();
      expect(async.pendingTimersDebugString, isEmpty);
    });

    fakeAsyncTest('delivers events incrementally over a stream longer than '
        'streamWaitTimeout', (async) {
      final body = StreamController<List<int>>();
      final service = ServiceClient(
        client: MockClient.streaming(
          (_, _) async =>
              StreamedResponse(body.stream, 200, headers: _sseHeaders),
        ),
      );

      final arrivals = <(int, int)>[];
      var done = false;
      service
          .getStreaming(
            _sampleUrl,
            enableSse: true,
            streamWaitTimeout: const Duration(milliseconds: 40),
          )
          .listen((event) {
            arrivals.add((event['i'] as int, async.elapsed.inMilliseconds));
          }, onDone: () => done = true);

      for (var i = 1; i <= 5; ++i) {
        async.elapse(const Duration(milliseconds: 25));
        body.add(utf8.encode('data: {"i":$i}\n'));
      }
      unawaited(body.close());
      async.flushMicrotasks();

      expect(arrivals, [for (var i = 1; i <= 5; ++i) (i, 25 * i)]);
      expect(done, isTrue);
      expect(async.pendingTimersDebugString, isEmpty);
    });

    fakeAsyncTest('stalling after 200 SSE headers before first event times out '
        'and does not retry', (async) {
      var attempts = 0;
      var cancelled = false;
      final body = StreamController<List<int>>(
        onCancel: () => cancelled = true,
      );
      final service = ServiceClient(
        client: MockClient.streaming((_, _) async {
          ++attempts;
          await Future<void>.delayed(const Duration(milliseconds: 15));
          return StreamedResponse(body.stream, 200, headers: _sseHeaders);
        }),
      );

      final received = <Object>[];
      Duration? errorAt;
      service
          .getStreaming(
            _sampleUrl,
            enableSse: true,
            streamWaitTimeout: const Duration(milliseconds: 40),
            retry: const NoDelayRetry.onCodes([Code.deadlineExceeded]),
          )
          .listen(
            received.add,
            onError: (Object e) {
              received.add(e);
              errorAt = async.elapsed;
            },
          );

      // 15ms for headers + 40ms waitTimeout = 55ms.
      async.elapse(const Duration(milliseconds: 54));
      expect(received, isEmpty);

      async.elapse(const Duration(milliseconds: 1));
      expect(received, [
        _isTimeout(
          const Duration(milliseconds: 40),
          message: contains('No data received'),
        ),
      ]);
      expect(errorAt, const Duration(milliseconds: 55));
      expect(attempts, 1, reason: 'must not retry after SSE response starts');
      expect(cancelled, isTrue);
      expect(async.pendingTimersDebugString, isEmpty);
    });

    fakeAsyncTest('stalling after an event times out and does not retry', (
      async,
    ) {
      var attempts = 0;
      var cancelled = false;
      final body = StreamController<List<int>>(onCancel: () => cancelled = true)
        ..add(utf8.encode('data: {"n":1}\n'));
      final service = ServiceClient(
        client: MockClient.streaming((_, _) async {
          ++attempts;
          return StreamedResponse(body.stream, 200, headers: _sseHeaders);
        }),
      );

      expect(
        service.getStreaming(
          _sampleUrl,
          enableSse: true,
          streamWaitTimeout: const Duration(milliseconds: 40),
          retry: const NoDelayRetry.onCodes([Code.deadlineExceeded]),
        ),
        emitsInOrder([
          {'n': 1},
          emitsError(_isTimeout(const Duration(milliseconds: 40))),
          emitsDone,
        ]),
      );
      async.elapse(const Duration(milliseconds: 40));
      expect(attempts, 1);
      expect(cancelled, isTrue);
      expect(async.pendingTimersDebugString, isEmpty);
    });

    fakeAsyncTest('SSE comments do not reset streamWaitTimeout', (async) {
      var cancelled = false;
      late final Timer timer;
      final body = StreamController<List<int>>(
        onCancel: () {
          cancelled = true;
          timer.cancel();
        },
      );
      timer = Timer.periodic(
        const Duration(milliseconds: 8),
        (_) => body.add(utf8.encode(': keepalive\n')),
      );

      final service = ServiceClient(
        client: MockClient.streaming(
          (_, _) async =>
              StreamedResponse(body.stream, 200, headers: _sseHeaders),
        ),
      );

      final received = <Object>[];
      service
          .getStreaming(
            _sampleUrl,
            enableSse: true,
            streamWaitTimeout: const Duration(milliseconds: 40),
          )
          .listen(received.add, onError: received.add);

      async.elapse(const Duration(milliseconds: 40));
      expect(received, [_isTimeout(const Duration(milliseconds: 40))]);
      expect(cancelled, isTrue);
      expect(async.pendingTimersDebugString, isEmpty);
    });

    fakeAsyncTest('incomplete SSE data lines do not reset streamWaitTimeout', (
      async,
    ) {
      var cancelled = false;
      late final Timer timer;
      final body = StreamController<List<int>>(
        onCancel: () {
          cancelled = true;
          timer.cancel();
        },
      )..add(utf8.encode('data: {"long":"'));
      timer = Timer.periodic(
        const Duration(milliseconds: 8),
        (_) => body.add(utf8.encode('a')),
      );

      final service = ServiceClient(
        client: MockClient.streaming(
          (_, _) async =>
              StreamedResponse(body.stream, 200, headers: _sseHeaders),
        ),
      );

      final received = <Object>[];
      service
          .getStreaming(
            _sampleUrl,
            enableSse: true,
            streamWaitTimeout: const Duration(milliseconds: 40),
          )
          .listen(received.add, onError: received.add);

      async.elapse(const Duration(milliseconds: 40));
      expect(received, [_isTimeout(const Duration(milliseconds: 40))]);
      expect(cancelled, isTrue);
      expect(async.pendingTimersDebugString, isEmpty);
    });

    fakeAsyncTest('completes SSE event split across prefix, multi-byte UTF-8, '
        'and comments within streamWaitTimeout', (async) {
      final rocket = utf8.encode('🚀');
      final body = StreamController<List<int>>();
      final service = ServiceClient(
        client: MockClient.streaming(
          (_, _) async =>
              StreamedResponse(body.stream, 200, headers: _sseHeaders),
        ),
      );

      expect(
        service
            .getStreaming(
              _sampleUrl,
              enableSse: true,
              streamWaitTimeout: const Duration(milliseconds: 40),
            )
            .toList(),
        completion([
          {'rocket': '🚀'},
          {'done': true},
        ]),
      );

      // Total time to complete first event is 35ms (< 40ms waitTimeout).
      async.elapse(const Duration(milliseconds: 10));
      body.add(utf8.encode(': comment\nda'));
      async.elapse(const Duration(milliseconds: 10));
      body.add([...utf8.encode('ta: {"rocket":"'), ...rocket.sublist(0, 2)]);
      async.elapse(const Duration(milliseconds: 15));
      body.add([...rocket.sublist(2), ...utf8.encode('"}\n')]);
      // Second event without trailing newline, flushed on close.
      async.elapse(const Duration(milliseconds: 30));
      body.add(utf8.encode('data: {"done":true}'));
      unawaited(body.close());
      async.flushMicrotasks();
      expect(async.pendingTimersDebugString, isEmpty);
    });

    fakeAsyncTest('timeout includes wait for headers and limits the whole '
        'stream even when events keep arriving', (async) {
      var cancelled = false;
      late final Timer eventTimer;
      final body = StreamController<List<int>>(
        onCancel: () {
          cancelled = true;
          eventTimer.cancel();
        },
      );
      final service = ServiceClient(
        client: MockClient.streaming((_, _) async {
          // 30ms for headers (< 40ms waitTimeout), then events every 15ms
          // (at 45, 60, 75, 90ms) until the 100ms total deadline fires.
          await Future<void>.delayed(const Duration(milliseconds: 30));
          eventTimer = Timer.periodic(
            const Duration(milliseconds: 15),
            (_) => body.add(utf8.encode('data: {"ok":1}\n')),
          );
          return StreamedResponse(body.stream, 200, headers: _sseHeaders);
        }),
      );

      final received = <Object>[];
      var done = false;
      Duration? errorAt;
      service
          .getStreaming(
            _sampleUrl,
            enableSse: true,
            timeout: const Duration(milliseconds: 100),
            streamWaitTimeout: const Duration(milliseconds: 40),
          )
          .listen(
            received.add,
            onError: (Object e) {
              received.add(e);
              errorAt = async.elapsed;
            },
            onDone: () => done = true,
          );

      async.elapse(const Duration(milliseconds: 100));
      expect(received, [
        for (var i = 0; i < 4; ++i) {'ok': 1},
        _isTimeout(
          const Duration(milliseconds: 100),
          message: contains('did not complete'),
        ),
      ]);
      expect(errorAt, const Duration(milliseconds: 100));
      expect(done, isTrue);
      expect(cancelled, isTrue);
      expect(async.pendingTimersDebugString, isEmpty);
    });

    fakeAsyncTest('dual timeout: streamWaitTimeout firing first immediately '
        'cancels a longer timeout timer', (async) {
      var cancelled = false;
      final body = StreamController<List<int>>(onCancel: () => cancelled = true)
        ..add(utf8.encode('data: {"n":1}\n'));
      final service = ServiceClient(
        client: MockClient.streaming(
          (_, _) async =>
              StreamedResponse(body.stream, 200, headers: _sseHeaders),
        ),
      );

      final received = <Object>[];
      service
          .getStreaming(
            _sampleUrl,
            enableSse: true,
            timeout: const Duration(milliseconds: 500),
            streamWaitTimeout: const Duration(milliseconds: 40),
          )
          .listen(received.add, onError: received.add);

      async.elapse(const Duration(milliseconds: 40));
      expect(received, [
        {'n': 1},
        _isTimeout(const Duration(milliseconds: 40)),
      ]);
      expect(cancelled, isTrue);
      expect(
        async.pendingTimersDebugString,
        isEmpty,
        reason: '500ms deadline timer must be cancelled immediately',
      );
    });

    fakeAsyncTest('dual timeout: simultaneous expiry emits one '
        'TimeoutException and cancels response once', (async) {
      var cancelCount = 0;
      final body = StreamController<List<int>>(onCancel: () => ++cancelCount);
      final service = ServiceClient(
        client: MockClient.streaming(
          (_, _) async =>
              StreamedResponse(body.stream, 200, headers: _sseHeaders),
        ),
      );

      final received = <Object>[];
      var doneCount = 0;
      service
          .getStreaming(
            _sampleUrl,
            enableSse: true,
            timeout: const Duration(milliseconds: 100), // Fires at 100ms
            streamWaitTimeout: const Duration(
              milliseconds: 40,
            ), // 60ms + 40ms = 100ms
          )
          .listen(
            received.add,
            onError: received.add,
            onDone: () => ++doneCount,
          );

      async.elapse(const Duration(milliseconds: 30));
      body.add(utf8.encode('data: {"n":1}\n'));
      async.elapse(const Duration(milliseconds: 30));
      body.add(utf8.encode('data: {"n":2}\n'));
      async.elapse(const Duration(milliseconds: 100));

      expect(received, [
        {'n': 1},
        {'n': 2},
        isA<TimeoutException>(),
      ]);
      expect(doneCount, 1);
      expect(cancelCount, 1);
      expect(async.pendingTimersDebugString, isEmpty);
    });

    fakeAsyncTest('mid-stream ClientException and FormatException clean up '
        'both timers and do not retry', (async) {
      for (final malformedJson in [false, true]) {
        var attempts = 0;
        var cancelled = false;
        final body = StreamController<List<int>>(
          onCancel: () => cancelled = true,
        )..add(utf8.encode('data: {"ok":1}\n'));
        final service = ServiceClient(
          client: MockClient.streaming((_, _) async {
            ++attempts;
            return StreamedResponse(body.stream, 200, headers: _sseHeaders);
          }),
        );

        final received = <Object>[];
        service
            .getStreaming(
              _sampleUrl,
              enableSse: true,
              timeout: const Duration(milliseconds: 100),
              streamWaitTimeout: const Duration(milliseconds: 40),
              retry: NoDelayRetry(retryIf: (_) => true, maxRetries: 3),
            )
            .listen(received.add, onError: received.add);

        async.elapse(const Duration(milliseconds: 10));
        if (malformedJson) {
          body.add(utf8.encode('data: {not json}\n'));
        } else {
          body.addError(ClientException('mid-stream reset'));
        }
        async.flushMicrotasks();

        expect(received, [
          {'ok': 1},
          malformedJson ? isA<FormatException>() : isA<ClientException>(),
        ]);
        expect(attempts, 1);
        expect(cancelled, isTrue);
        expect(async.pendingTimersDebugString, isEmpty);
      }
    });

    fakeAsyncTest('pausing stops streamWaitTimeout and resuming restarts it', (
      async,
    ) {
      var cancelled = false;
      final body = StreamController<List<int>>(onCancel: () => cancelled = true)
        ..add(utf8.encode('data: {"i":1}\n'));
      final service = ServiceClient(
        client: MockClient.streaming(
          (_, _) async =>
              StreamedResponse(body.stream, 200, headers: _sseHeaders),
        ),
      );

      final received = <Object>[];
      final sub = service
          .getStreaming(
            _sampleUrl,
            enableSse: true,
            streamWaitTimeout: const Duration(milliseconds: 40),
          )
          .listen(received.add, onError: received.add);

      // Event 1 delivered, then wait half of streamWaitTimeout before pausing.
      async.elapse(const Duration(milliseconds: 20));
      expect(received, [
        {'i': 1},
      ]);

      // Pause for 5x streamWaitTimeout: must not time out.
      sub.pause();
      async.elapse(const Duration(milliseconds: 200));
      expect(received, hasLength(1));
      expect(cancelled, isFalse);

      // Resume: server stays silent -> must time out after streamWaitTimeout.
      sub.resume();
      async.elapse(const Duration(milliseconds: 39));
      expect(received, hasLength(1));
      async.elapse(const Duration(milliseconds: 1));
      expect(received, [
        {'i': 1},
        _isTimeout(const Duration(milliseconds: 40)),
      ]);
      expect(cancelled, isTrue);
      expect(async.pendingTimersDebugString, isEmpty);
    });

    fakeAsyncTest('timeout counts time spent paused while streaming', (async) {
      var cancelled = false;
      final body = StreamController<List<int>>(onCancel: () => cancelled = true)
        ..add(utf8.encode('data: {"i":1}\n'));
      final service = ServiceClient(
        client: MockClient.streaming(
          (_, _) async =>
              StreamedResponse(body.stream, 200, headers: _sseHeaders),
        ),
      );

      final received = <Object>[];
      var done = false;
      late final StreamSubscription<Map<String, dynamic>> sub;
      sub = service
          .getStreaming(
            _sampleUrl,
            enableSse: true,
            timeout: const Duration(milliseconds: 100),
          )
          .listen(
            (event) {
              received.add(event);
              sub.pause(
                Future<void>.delayed(const Duration(milliseconds: 300)),
              );
            },
            onError: received.add,
            onDone: () => done = true,
          );

      async.elapse(const Duration(milliseconds: 100));
      expect(cancelled, isTrue);

      async.elapse(const Duration(milliseconds: 200));
      expect(received, [
        {'i': 1},
        _isTimeout(const Duration(milliseconds: 100)),
      ]);
      expect(done, isTrue);
      expect(async.pendingTimersDebugString, isEmpty);
    });

    fakeAsyncTest('cancelling while paused cancels response and clears both '
        'timers', (async) {
      var cancelled = false;
      final body = StreamController<List<int>>(
        // Return a Future created in the FakeAsync zone (returning null yields
        // the root-zone `_nullFuture`, which `FakeAsync.flushMicrotasks` does
        // not drain).
        onCancel: () {
          cancelled = true;
          return Future<void>.value();
        },
      )..add(utf8.encode('data: {"i":1}\n'));
      final service = ServiceClient(
        client: MockClient.streaming(
          (_, _) async =>
              StreamedResponse(body.stream, 200, headers: _sseHeaders),
        ),
      );

      final received = <Object>[];
      late final StreamSubscription<Map<String, dynamic>> sub;
      sub = service
          .getStreaming(
            _sampleUrl,
            enableSse: true,
            timeout: const Duration(milliseconds: 100),
            streamWaitTimeout: const Duration(milliseconds: 40),
          )
          .listen((event) {
            received.add(event);
            sub.pause();
          }, onError: received.add);

      async.flushMicrotasks();
      expect(received, [
        {'i': 1},
      ]);

      var cancelDone = false;
      unawaited(sub.cancel().then((_) => cancelDone = true));
      async.flushMicrotasks();
      expect(cancelDone, isTrue);
      expect(cancelled, isTrue);
      expect(async.pendingTimersDebugString, isEmpty);
    });

    test(
      'cancelling while waiting for more events cancels the response',
      () async {
        var cancelled = false;
        final events = StreamController<List<int>>(
          onCancel: () => cancelled = true,
        )..add(utf8.encode('data: {"fruit":"apple"}\n'));
        final service = ServiceClient(
          client: MockClient.streaming(
            (request, body) async =>
                StreamedResponse(events.stream, 200, headers: _sseHeaders),
          ),
        );

        final received = Completer<void>();
        final subscription = service
            .getStreaming(_sampleUrl, enableSse: true)
            .listen((_) => received.complete());
        await received.future;
        // Let the request wait for more events, which the server never sends.
        await pumpEventQueue();

        await subscription.cancel();
        expect(cancelled, isTrue, reason: 'the response should be cancelled');
      },
    );

    test('forwards errors from cancelling an event stream response', () async {
      final received = Completer<void>();
      final body = StreamController<List<int>>(
        onCancel: () => Future<void>.error(ClientException('cancel failed')),
      )..add(utf8.encode('data: {"fruit":"apple"}\n'));
      final service = ServiceClient(
        client: MockClient.streaming(
          (request, _) async =>
              StreamedResponse(body.stream, 200, headers: _sseHeaders),
        ),
      );

      final subscription = service
          .getStreaming(_sampleUrl, enableSse: true)
          .listen((_) => received.complete());
      await received.future;
      await pumpEventQueue();

      await expectLater(
        subscription.cancel(),
        throwsA(
          isA<ClientException>().having(
            (e) => e.message,
            'message',
            'cancel failed',
          ),
        ),
      );
    });
  });

  group('Retry Backoff', () {
    fakeAsyncTest('retries timed-out unary attempt with fresh timeout budget '
        'even when backoff exceeds timeout', (async) {
      var attempts = 0;
      final service = ServiceClient(
        client: MockClient.streaming((_, _) async {
          if (++attempts == 1) {
            return Completer<StreamedResponse>().future;
          }
          await Future<void>.delayed(const Duration(milliseconds: 80));
          return StreamedResponse(Stream.value(utf8.encode('{"u":2}')), 200);
        }),
      );

      // 5s backoff delay >> 100ms timeout; Attempt 2 takes 80ms (< 100ms).
      expect(
        service.get(
          _sampleUrl,
          timeout: const Duration(milliseconds: 100),
          retry: const ExponentialRetry.onCodes(
            [Code.deadlineExceeded],
            initialDelay: Duration(seconds: 5),
            maxDelay: Duration(seconds: 5),
          ),
        ),
        completion({'u': 2}),
      );

      async.elapse(const Duration(seconds: 6));
      expect(attempts, 2);
      expect(async.pendingTimersDebugString, isEmpty);
    });

    fakeAsyncTest('retries timed-out streaming attempt with fresh timeout '
        'budget even when backoff exceeds timeout', (async) {
      var attempts = 0;
      final service = ServiceClient(
        client: MockClient.streaming((_, _) async {
          if (++attempts == 1) {
            return Completer<StreamedResponse>().future;
          }
          await Future<void>.delayed(const Duration(milliseconds: 80));
          return StreamedResponse(
            Stream.value(utf8.encode('data: {"s":2}\n')),
            200,
            headers: _sseHeaders,
          );
        }),
      );

      // 5s backoff delay >> 100ms timeout; Attempt 2 takes 80ms (< 100ms).
      expect(
        service
            .getStreaming(
              _sampleUrl,
              enableSse: true,
              timeout: const Duration(milliseconds: 100),
              retry: const ExponentialRetry.onCodes(
                [Code.deadlineExceeded],
                initialDelay: Duration(seconds: 5),
                maxDelay: Duration(seconds: 5),
              ),
            )
            .toList(),
        completion([
          {'s': 2},
        ]),
      );

      async.elapse(const Duration(seconds: 6));
      expect(attempts, 2);
      expect(async.pendingTimersDebugString, isEmpty);
    });

    fakeAsyncTest('stops retrying when maxRetryInterval budget runs out', (
      async,
    ) {
      var attempts = 0;
      final service = ServiceClient(
        client: MockClient((_) {
          ++attempts;
          return Completer<Response>().future;
        }),
      );

      expect(
        service.get(
          _sampleUrl,
          timeout: const Duration(milliseconds: 100),
          retry: const ExponentialRetry.onCodes([
            Code.deadlineExceeded,
          ], maxRetryInterval: Duration(seconds: 10)),
        ),
        throwsA(_isTimeout(const Duration(milliseconds: 100))),
      );
      async.elapse(const Duration(minutes: 2));
      expect(attempts, greaterThan(1));
      expect(async.pendingTimersDebugString, isEmpty);
    });

    fakeAsyncTest('pausing during backoff keeps Attempt 2 paused even if '
        'Attempt 2 headers arrive before resume', (async) {
      var attempts = 0;
      var attempt2Paused = false;
      final attempt2Body = StreamController<List<int>>(
        onPause: () => attempt2Paused = true,
        onResume: () => attempt2Paused = false,
      );
      final service = ServiceClient(
        client: MockClient.streaming((_, _) async {
          if (++attempts == 1) {
            return StreamedResponse(Stream.value(utf8.encode('busy')), 503);
          }
          return StreamedResponse(
            attempt2Body.stream,
            200,
            headers: _sseHeaders,
          );
        }),
      );

      final received = <Object>[];
      var done = false;
      final sub = service
          .getStreaming(
            _sampleUrl,
            enableSse: true,
            streamWaitTimeout: const Duration(milliseconds: 40),
            retry: const ExponentialRetry.onCodes(
              [Code.unavailable],
              initialDelay: Duration(milliseconds: 50),
              maxDelay: Duration(milliseconds: 50),
            ),
          )
          .listen(
            received.add,
            onError: received.add,
            onDone: () => done = true,
          );

      // Attempt 1 fails with 503 -> enters Retry Backoff. Pause while in
      // Retry Backoff.
      async.flushMicrotasks();
      expect(attempts, 1);
      sub.pause();

      // Retry Backoff expires, Attempt 2 starts and returns headers while still
      // paused. Elapse well past streamWaitTimeout: must not time out.
      async.elapse(const Duration(milliseconds: 300));
      expect(attempts, 2);
      expect(attempt2Paused, isTrue);
      expect(received, isEmpty);

      sub.resume();
      async.flushMicrotasks();
      expect(attempt2Paused, isFalse);

      attempt2Body.add(utf8.encode('data: {"ok":2}\n'));
      unawaited(attempt2Body.close());
      async.flushMicrotasks();
      expect(received, [
        {'ok': 2},
      ]);
      expect(done, isTrue);
      expect(async.pendingTimersDebugString, isEmpty);
    });

    fakeAsyncTest('pausing and resuming during backoff does not start a '
        'stall timer', (async) {
      var attempts = 0;
      final service = ServiceClient(
        client: MockClient((_) async {
          if (++attempts == 1) return Response('busy', 503);
          return Response('data: {"ok":2}\n', 200, headers: _sseHeaders);
        }),
      );

      final received = <Object>[];
      var done = false;
      final sub = service
          .getStreaming(
            _sampleUrl,
            enableSse: true,
            streamWaitTimeout: const Duration(milliseconds: 40),
            // Deterministic backoff much longer than streamWaitTimeout via a
            // custom RetryRunner? ExponentialRetry uses full jitter, so use a
            // large initialDelay and elapse enough to finish after resuming.
            retry: const ExponentialRetry.onCodes(
              [Code.unavailable],
              initialDelay: Duration(seconds: 10),
              maxDelay: Duration(seconds: 10),
            ),
          )
          .listen(
            received.add,
            onError: received.add,
            onDone: () => done = true,
          );

      // Attempt 1 fails with 503 -> Retry Backoff has only 1 timer
      // (_retryTimer).
      async.flushMicrotasks();
      expect(attempts, 1);
      expect(async.pendingTimers, hasLength(1));

      // Pause and resume while still in Retry Backoff: must NOT arm
      // _stallTimer.
      sub
        ..pause()
        ..resume();
      async.flushMicrotasks();
      expect(
        async.pendingTimers,
        hasLength(1),
        reason: 'only _retryTimer should be active in Retry Backoff',
      );

      async.elapse(const Duration(seconds: 11));
      expect(attempts, 2);
      expect(received, [
        {'ok': 2},
      ]);
      expect(done, isTrue);
      expect(async.pendingTimersDebugString, isEmpty);
    });

    fakeAsyncTest('throwing retryIf fails the call instead of hanging', (
      async,
    ) {
      final retry = ExponentialRetry(
        retryIf: (e) => (e as ServiceException).statusCode == 503,
        maxRetries: 3,
      );

      for (final (label, send) in [
        (
          'ClientException',
          (Request _) => Future<Response>.error(ClientException('network')),
        ),
        ('TimeoutException', (Request _) => Completer<Response>().future),
      ]) {
        var attempts = 0;
        final uncaught = <Object>[];

        runZonedGuarded(() {
          final service = ServiceClient(
            client: MockClient((request) {
              ++attempts;
              return send(request);
            }),
          );

          expect(
            service.get(
              _sampleUrl,
              timeout: const Duration(milliseconds: 100),
              retry: retry,
            ),
            throwsA(isA<TypeError>()),
            reason: 'unary $label',
          );
          expect(
            service.getStreaming(
              _sampleUrl,
              enableSse: true,
              timeout: const Duration(milliseconds: 100),
              streamWaitTimeout: const Duration(milliseconds: 40),
              retry: retry,
            ),
            emitsInOrder([emitsError(isA<TypeError>()), emitsDone]),
            reason: 'streaming $label',
          );

          async.elapse(const Duration(milliseconds: 100));
        }, (e, _) => uncaught.add(e));

        expect(attempts, 2, reason: label);
        expect(uncaught, isEmpty, reason: label);
        expect(async.pendingTimersDebugString, isEmpty, reason: label);
      }
    });

    fakeAsyncTest('cancelling while waiting to retry stops waiting', (async) {
      var requestCount = 0;
      final service = ServiceClient(
        client: MockClient((request) async {
          ++requestCount;
          return Response('', 503);
        }),
      );

      // Not `neverCalled`, whose timers would be counted as pending below.
      final received = <Object>[];
      final subscription = service
          .getStreaming(
            _sampleUrl,
            enableSse: true,
            retry: const ExponentialRetry.onCodes([Code.unavailable]),
          )
          .listen(received.add, onError: received.add);
      // Let the first attempt fail, so that the request waits to retry it.
      async.flushMicrotasks();
      expect(requestCount, 1);
      expect(
        async.pendingTimers,
        hasLength(1),
        reason: 'the request should be waiting to retry',
      );

      unawaited(subscription.cancel());
      async.flushMicrotasks();
      expect(
        async.pendingTimersDebugString,
        isEmpty,
        reason: 'the wait to retry should stop',
      );
      async.elapse(const Duration(minutes: 5));
      expect(requestCount, 1, reason: 'there should be no more attempts');
      expect(received, isEmpty);
    });
  });

  group('Done', () {
    fakeAsyncTest('cancelOnError true and false both cancel response exactly '
        'once on timeout', (async) {
      for (final cancelOnError in [false, true]) {
        var cancelCount = 0;
        final body = StreamController<List<int>>(onCancel: () => ++cancelCount)
          ..add(utf8.encode('data: {"i":1}\n'));
        final service = ServiceClient(
          client: MockClient.streaming(
            (_, _) async =>
                StreamedResponse(body.stream, 200, headers: _sseHeaders),
          ),
        );

        final received = <Object>[];
        var doneCount = 0;
        service
            .getStreaming(
              _sampleUrl,
              enableSse: true,
              streamWaitTimeout: const Duration(milliseconds: 40),
            )
            .listen(
              received.add,
              onError: received.add,
              onDone: () => ++doneCount,
              cancelOnError: cancelOnError,
            );

        async.elapse(const Duration(milliseconds: 40));
        expect(received, [
          {'i': 1},
          _isTimeout(const Duration(milliseconds: 40)),
        ]);
        expect(doneCount, cancelOnError ? 0 : 1);
        expect(cancelCount, 1);
        expect(async.pendingTimersDebugString, isEmpty);
      }
    });
  });

  group('Abandoned Attempts and Cleanup', () {
    fakeAsyncTest('Attempt 1 late response arriving while Attempt 2 is in '
        'flight is discarded and cancelled', (async) {
      final attempt1Completer = Completer<StreamedResponse>();
      var attempt1Cancelled = false;
      final attempt1Body = StreamController<List<int>>(
        onCancel: () => attempt1Cancelled = true,
      )..add(utf8.encode('{"stale":true}'));
      var attempts = 0;

      final service = ServiceClient(
        client: MockClient.streaming((_, _) {
          if (++attempts == 1) return attempt1Completer.future;
          return Future.delayed(
            const Duration(milliseconds: 50),
            () => StreamedResponse(
              Stream.value(utf8.encode('{"fresh":true}')),
              200,
            ),
          );
        }),
      );

      expect(
        service.get(
          _sampleUrl,
          timeout: const Duration(milliseconds: 100),
          retry: const NoDelayRetry.onCodes([Code.deadlineExceeded]),
        ),
        completion({'fresh': true}),
      );

      // Attempt 1 times out at 100ms; Attempt 2 starts and is still in
      // Awaiting Headers.
      async.elapse(const Duration(milliseconds: 110));
      expect(attempts, 2);

      // Attempt 1 resolves late while Attempt 2 is active.
      attempt1Completer.complete(StreamedResponse(attempt1Body.stream, 200));
      async.elapse(const Duration(milliseconds: 50));
      expect(attempt1Cancelled, isTrue);
      expect(async.pendingTimersDebugString, isEmpty);
    });

    fakeAsyncTest('Attempt 1 late send error while Attempt 2 is active ignores '
        'Exception and rethrows Error', (async) {
      for (final lateError in <Object>[
        ClientException('late transport error'),
        StateError('late client bug'),
      ]) {
        var attempts = 0;
        final uncaught = <Object>[];

        runZonedGuarded(() {
          // Created inside the guarded zone so error propagation stays in zone.
          final attempt1Completer = Completer<StreamedResponse>();
          final service = ServiceClient(
            client: MockClient.streaming((_, _) {
              if (++attempts == 1) return attempt1Completer.future;
              return Future.delayed(
                const Duration(milliseconds: 50),
                () => StreamedResponse(
                  Stream.value(utf8.encode('{"fresh":true}')),
                  200,
                ),
              );
            }),
          );

          expect(
            service.get(
              _sampleUrl,
              timeout: const Duration(milliseconds: 100),
              retry: const NoDelayRetry.onCodes([Code.deadlineExceeded]),
            ),
            completion({'fresh': true}),
          );

          async.elapse(const Duration(milliseconds: 110));
          expect(attempts, 2);
          attempt1Completer.completeError(lateError);
          async.elapse(const Duration(milliseconds: 50));
        }, (e, _) => uncaught.add(e));

        if (lateError is Exception) {
          expect(uncaught, isEmpty);
        } else {
          expect(uncaught, [lateError]);
        }
        expect(async.pendingTimersDebugString, isEmpty);
      }
    });

    test(
      'cancelling before response is received cancels the late response',
      () async {
        final requested = Completer<void>();
        final respond = Completer<void>();
        var cancelled = false;
        final service = ServiceClient(
          client: MockClient.streaming((request, body) async {
            requested.complete();
            await respond.future;
            return StreamedResponse(
              StreamController<List<int>>(onCancel: () => cancelled = true)
                  .stream,
              200,
              headers: _sseHeaders,
            );
          }),
        );

        final subscription = service
            .getStreaming(_sampleUrl, enableSse: true)
            .listen(neverCalled);
        await requested.future;
        final cancelling = subscription.cancel();
        respond.complete();
        await pumpEventQueue();
        expect(
          cancelled,
          isTrue,
          reason: 'nothing reads a response that starts after cancelling',
        );
        await cancelling;
      },
    );

    test('ignores Exceptions when cancelling an abandoned response', () async {
      final requested = Completer<void>();
      final respond = Completer<void>();
      final service = ServiceClient(
        client: MockClient.streaming((request, body) async {
          requested.complete();
          await respond.future;
          return StreamedResponse(
            StreamController<List<int>>(
              onCancel: () => Future<void>.error(ClientException('io failure')),
            ).stream,
            200,
            headers: _sseHeaders,
          );
        }),
      );

      final subscription = service
          .getStreaming(_sampleUrl, enableSse: true)
          .listen(neverCalled);
      await requested.future;
      await subscription.cancel();
      respond.complete();
      await pumpEventQueue();
    });

    test(
      'does not ignore Errors when cancelling an abandoned response',
      () async {
        final requested = Completer<void>();
        final respond = Completer<void>();
        final uncaught = <Object>[];

        await runZonedGuarded(() async {
          final service = ServiceClient(
            client: MockClient.streaming((request, body) async {
              requested.complete();
              await respond.future;
              return StreamedResponse(
                StreamController<List<int>>(
                  onCancel: () => Future<void>.error(StateError('client bug')),
                ).stream,
                200,
                headers: _sseHeaders,
              );
            }),
          );

          final subscription = service
              .getStreaming(_sampleUrl, enableSse: true)
              .listen(neverCalled);
          await requested.future;
          await subscription.cancel();
          respond.complete();
          await pumpEventQueue();
        }, (error, _) => uncaught.add(error));

        expect(uncaught, [isA<StateError>()]);
      },
    );

    test(
      'ignores Exceptions from a request that fails after cancelling',
      () async {
        final requested = Completer<void>();
        final respond = Completer<void>();
        final service = ServiceClient(
          client: MockClient((request) async {
            requested.complete();
            await respond.future;
            return Future.error(ClientException('io failure'));
          }),
        );

        final subscription = service
            .getStreaming(_sampleUrl, enableSse: true)
            .listen(neverCalled);
        await requested.future;
        await subscription.cancel();
        respond.complete();
        await pumpEventQueue();
      },
    );

    test(
      'does not ignore Errors from a request that fails after cancelling',
      () async {
        final requested = Completer<void>();
        final respond = Completer<void>();
        final uncaught = <Object>[];

        await runZonedGuarded(() async {
          final service = ServiceClient(
            client: MockClient((request) async {
              requested.complete();
              await respond.future;
              return Future.error(StateError('client bug'));
            }),
          );

          final subscription = service
              .getStreaming(_sampleUrl, enableSse: true)
              .listen(neverCalled);
          await requested.future;
          await subscription.cancel();
          respond.complete();
          await pumpEventQueue();
        }, (error, _) => uncaught.add(error));

        expect(uncaught, [isA<StateError>()]);
      },
    );

    fakeAsyncTest('timeout cleanup ignores Exception but surfaces Error from '
        'response.stream.cancel()', (async) {
      for (final cancelError in <Object>[
        ClientException('broken pipe on cancel'),
        StateError('bug in cancel'),
      ]) {
        var cancelled = false;
        final uncaught = <Object>[];

        runZonedGuarded(() {
          final body = StreamController<List<int>>(
            onCancel: () {
              cancelled = true;
              return Future<void>.error(cancelError);
            },
          )..add(utf8.encode('{"a":'));
          final service = ServiceClient(
            client: MockClient.streaming(
              (_, _) async => StreamedResponse(body.stream, 200),
            ),
          );

          expect(
            service.get(_sampleUrl, timeout: const Duration(milliseconds: 100)),
            throwsA(_isTimeout(const Duration(milliseconds: 100))),
          );
          async
            ..elapse(const Duration(milliseconds: 100))
            ..flushMicrotasks();
        }, (e, _) => uncaught.add(e));

        expect(cancelled, isTrue);
        if (cancelError is Exception) {
          expect(uncaught, isEmpty);
        } else {
          expect(uncaught, [cancelError]);
        }
        expect(async.pendingTimersDebugString, isEmpty);
      }
    });
  });

  group('Pause and Resume', () {
    // The next three tests exercise the three guards inside `_pause`'s
    // deferred microtask (see `state_machine.svg`):
    // `subscription != null && !subscription.isPaused && _controller.isPaused`.
    fakeAsyncTest('deferred _pause guard 1: response ending in same turn '
        'cancels deadline timer before pause takes effect', (async) {
      final service = ServiceClient(
        client: MockClient(
          // With trailing newline, the event arrives just before onDone.
          (_) async =>
              Response('data: {"fruit":"apple"}\n', 200, headers: _sseHeaders),
        ),
      );

      final received = <Object>[];
      var done = false;
      late final StreamSubscription<Map<String, dynamic>> sub;
      sub = service
          .getStreaming(
            _sampleUrl,
            enableSse: true,
            timeout: const Duration(milliseconds: 100),
          )
          .listen(
            (event) {
              received.add(event);
              // Pause longer than timeout on the final event.
              sub.pause(
                Future<void>.delayed(const Duration(milliseconds: 200)),
              );
            },
            onError: received.add,
            onDone: () => done = true,
          );

      async.elapse(const Duration(milliseconds: 200));
      expect(received, [
        {'fruit': 'apple'},
      ]);
      expect(done, isTrue);
      expect(async.pendingTimersDebugString, isEmpty);
    });

    fakeAsyncTest('deferred _pause guard 2: headers arriving before pause '
        'microtask runs does not double-pause the subscription', (async) {
      // A synchronous completer lets `_onResponse` -> `_listen` pause
      // `_subscription` *before* `_pause`'s scheduled microtask runs. Without
      // `!subscription.isPaused`, the microtask would pause it a second time
      // and a single `resume()` would hang.
      final responseCompleter = Completer<StreamedResponse>.sync();
      final body = StreamController<List<int>>()
        ..add(utf8.encode('data: {"ok":1}\n'));
      unawaited(body.close());

      final service = ServiceClient(
        client: MockClient.streaming((_, _) => responseCompleter.future),
      );

      final received = <Object>[];
      var done = false;
      // Pause schedules the deferred microtask; completing synchronously runs
      // `_listen` (which pauses `_subscription`) before that microtask fires.
      final sub =
          service
              .getStreaming(
                _sampleUrl,
                enableSse: true,
                streamWaitTimeout: const Duration(milliseconds: 40),
              )
              .listen(
                received.add,
                onError: received.add,
                onDone: () => done = true,
              )
            ..pause();
      responseCompleter.complete(
        StreamedResponse(body.stream, 200, headers: _sseHeaders),
      );
      async.flushMicrotasks();
      expect(received, isEmpty);

      // A single resume must be enough to deliver the event and finish.
      sub.resume();
      async.flushMicrotasks();
      expect(received, [
        {'ok': 1},
      ]);
      expect(done, isTrue);
      expect(async.pendingTimersDebugString, isEmpty);
    });

    fakeAsyncTest('deferred _pause guard 3: synchronous pause() followed by '
        'resume() does not leave subscription paused', (async) {
      final body = StreamController<List<int>>();
      final service = ServiceClient(
        client: MockClient.streaming(
          (_, _) async =>
              StreamedResponse(body.stream, 200, headers: _sseHeaders),
        ),
      );

      final received = <Object>[];
      var done = false;
      final sub = service
          .getStreaming(
            _sampleUrl,
            enableSse: true,
            streamWaitTimeout: const Duration(milliseconds: 40),
          )
          .listen(
            received.add,
            onError: received.add,
            onDone: () => done = true,
          );

      // Enter Streaming SSE first so `_subscription` is non-null.
      async.flushMicrotasks();

      // Pause and resume in the same turn, before `_pause`'s microtask fires.
      sub
        ..pause()
        ..resume();
      async.flushMicrotasks();

      body.add(utf8.encode('data: {"ok":1}\n'));
      unawaited(body.close());
      async.flushMicrotasks();
      expect(received, [
        {'ok': 1},
      ]);
      expect(done, isTrue);
      expect(async.pendingTimersDebugString, isEmpty);
    });
  });
}

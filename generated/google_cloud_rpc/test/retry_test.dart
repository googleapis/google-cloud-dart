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

import 'dart:async';
import 'dart:math';

import 'package:clock/clock.dart';
import 'package:fake_async/fake_async.dart';
import 'package:google_cloud_rpc/exceptions.dart';
import 'package:google_cloud_rpc/retry.dart';
import 'package:google_cloud_rpc/rpc.dart';
import 'package:google_cloud_rpc/src/retry.dart'
    show delaySequence, matchesStatusCode;
import 'package:http/http.dart' as http;
import 'package:test/test.dart';

void main() {
  group('delaySequence', () {
    test('calculates exponential backoff correctly', () {
      final delays = delaySequence(
        maxRetries: 5,
        initialDelay: const Duration(seconds: 1),
        delayMultiplier: 2.5,
        maxDelay: const Duration(seconds: 100),
      ).toList();

      expect(delays, [
        const Duration(seconds: 1),
        const Duration(seconds: 2, milliseconds: 500),
        const Duration(seconds: 6, milliseconds: 250),
        const Duration(seconds: 15, milliseconds: 625),
        const Duration(seconds: 39, milliseconds: 62, microseconds: 500),
      ]);
    });

    test('respects maxDelay', () {
      final delays = delaySequence(
        maxRetries: 5,
        initialDelay: const Duration(seconds: 1),
        delayMultiplier: 2.5,
        maxDelay: const Duration(seconds: 16),
      ).toList();

      expect(delays, [
        const Duration(seconds: 1),
        const Duration(seconds: 2, milliseconds: 500),
        const Duration(seconds: 6, milliseconds: 250),
        const Duration(seconds: 15, milliseconds: 625),
        const Duration(seconds: 16),
      ]);
    });

    test('respects maxRetryInterval', () {
      var time = DateTime.now();
      final clock = Clock(() => time);
      final delays = delaySequence(
        initialDelay: const Duration(seconds: 1),
        delayMultiplier: 2,
        maxDelay: const Duration(seconds: 10),
        maxRetryInterval: const Duration(seconds: 3),
        clock: clock,
      ).iterator;

      expect(delays.moveNext(), isTrue);
      expect(delays.current, const Duration(seconds: 1));
      time = time.add(delays.current);

      expect(delays.moveNext(), isTrue);
      expect(delays.current, const Duration(seconds: 2));
      time = time.add(delays.current);

      expect(delays.moveNext(), isTrue);
      expect(delays.current, const Duration(seconds: 4));
      time = time.add(delays.current);

      expect(delays.moveNext(), isFalse);
    });

    test('applies jitter within bounds when configured', () {
      final delays = delaySequence(
        maxRetries: 20,
        initialDelay: const Duration(seconds: 10),
        delayMultiplier: 1.0,
        maxDelay: const Duration(seconds: 10),
        jitter: 0.2,
        random: Random(42),
      ).toList();

      expect(delays, hasLength(20));
      for (final d in delays) {
        expect(d, greaterThanOrEqualTo(const Duration(seconds: 8)));
        expect(d, lessThanOrEqualTo(const Duration(seconds: 10)));
      }
      expect(delays.toSet().length, greaterThan(1));
    });

    test('matches the documented jitter example', () {
      final delays = delaySequence(
        maxRetries: 6,
        initialDelay: const Duration(seconds: 1),
        maxDelay: const Duration(seconds: 10),
        delayMultiplier: 2,
        jitter: 0.2,
        random: Random(42),
      ).toList();

      const unjittered = [
        Duration(seconds: 1),
        Duration(seconds: 2),
        Duration(seconds: 4),
        Duration(seconds: 8),
        Duration(seconds: 10),
        Duration(seconds: 10),
      ];
      expect(delays, hasLength(unjittered.length));
      expect(delays, isNot(unjittered));
      for (var i = 0; i < delays.length; i++) {
        expect(delays[i], greaterThanOrEqualTo(unjittered[i] * 0.8));
        expect(delays[i], lessThanOrEqualTo(unjittered[i]));
      }
    });
  });

  group('matchesStatusCode', () {
    test('matches gRPC status codes', () {
      final unavailable = ServiceUnavailableException(
        'unavailable',
        status: Status(
          code: 14, // UNAVAILABLE
        ),
      );
      expect(matchesStatusCode(unavailable, const [Code.unavailable]), isTrue);
      expect(
        matchesStatusCode(unavailable, const [
          Code.deadlineExceeded,
          Code.unavailable,
        ]),
        isTrue,
      );
      expect(
        matchesStatusCode(unavailable, const [Code.deadlineExceeded]),
        isFalse,
      );
    });

    test('distinguishes gRPC status codes with the same HTTP status', () {
      final aborted = ConflictException(
        'aborted',
        status: Status(
          code: 10, // ABORTED
        ),
      );
      expect(matchesStatusCode(aborted, const [Code.aborted]), isTrue);
      expect(matchesStatusCode(aborted, const [Code.alreadyExists]), isFalse);

      final dataLoss = InternalServerErrorException(
        'data loss',
        status: Status(
          code: 15, // DATA_LOSS
        ),
      );
      expect(matchesStatusCode(dataLoss, const [Code.dataLoss]), isTrue);
      expect(matchesStatusCode(dataLoss, const [Code.internal]), isFalse);
    });

    test('matches HTTP status codes', () {
      expect(
        matchesStatusCode(ServiceUnavailableException('503'), const [
          Code.unavailable,
        ]),
        isTrue,
      );
      expect(
        matchesStatusCode(GatewayTimeoutException('504'), const [
          Code.deadlineExceeded,
        ]),
        isTrue,
      );
      expect(
        matchesStatusCode(TooManyRequestsException('429'), const [
          Code.resourceExhausted,
        ]),
        isTrue,
      );
      expect(
        matchesStatusCode(BadRequestException('400'), const [
          Code.deadlineExceeded,
          Code.unavailable,
        ]),
        isFalse,
      );
    });

    test('matches HTTP status codes when the status has the HTTP code', () {
      // A REST error response like `{"error": {"code": 503, ...}}`.
      final error = ServiceUnavailableException(
        'unavailable',
        status: Status(code: 503, message: 'unavailable'),
      );
      expect(matchesStatusCode(error, const [Code.unavailable]), isTrue);
      expect(matchesStatusCode(error, const [Code.internal]), isFalse);
    });

    test('cannot distinguish codes that share an HTTP status code', () {
      expect(
        matchesStatusCode(ConflictException('409'), const [Code.aborted]),
        isTrue,
      );
      expect(
        matchesStatusCode(ConflictException('409'), const [Code.alreadyExists]),
        isTrue,
      );
    });

    test('treats a transport failure as UNAVAILABLE', () {
      final error = http.ClientException('connection refused');
      expect(matchesStatusCode(error, const [Code.unavailable]), isTrue);
      expect(matchesStatusCode(error, const [Code.deadlineExceeded]), isFalse);
    });

    test('treats a timeout as DEADLINE_EXCEEDED', () {
      final error = TimeoutException('timed out', const Duration(seconds: 1));
      expect(matchesStatusCode(error, const [Code.deadlineExceeded]), isTrue);
      expect(matchesStatusCode(error, const [Code.unavailable]), isFalse);
    });

    test('does not match other errors', () {
      expect(
        matchesStatusCode(const FormatException('bad json'), const [
          Code.unavailable,
        ]),
        isFalse,
      );
      expect(
        matchesStatusCode(StateError('bug'), const [Code.unknown]),
        isFalse,
      );
      expect(
        matchesStatusCode(ServiceUnavailableException('503'), []),
        isFalse,
      );
    });
  });

  group('NoRetry', () {
    test('returns the result', () async {
      expect(await noRetry.run(() async => 5), 5);
    });

    test('does not retry', () async {
      var count = 0;
      await expectLater(
        noRetry.run<int>(() async {
          ++count;
          throw http.ClientException('transport failure');
        }),
        throwsA(isA<http.ClientException>()),
      );
      expect(count, 1);
    });

    test('rejects every failure', () {
      expect(noRetry.isRetryable(http.ClientException('failure')), isFalse);
      expect(noRetry.delays(), isEmpty);
    });

    test('no delays', () {
      expect(noRetry.delays(), isEmpty);
    });
  });

  group('ExponentialRetry', () {
    test('first try succeeds', () async {
      expect(
        await const ExponentialRetry.onCodes([
          Code.unavailable,
        ]).run(() async => 5),
        5,
      );
    });

    test('first try fails, unretryable failure', () async {
      var count = 0;
      await expectLater(
        const ExponentialRetry.onCodes([Code.unavailable]).run<int>(() async {
          ++count;
          throw BadRequestException('bad request');
        }),
        throwsA(isA<BadRequestException>()),
      );
      expect(count, 1);
    });

    test('first try fails, no retries', () async {
      var count = 0;
      expect(
        () => const ExponentialRetry.onCodes([Code.unavailable], maxRetries: 0)
            .run(() async {
              ++count;
              if (count == 1) {
                throw http.ClientException('transport failure');
              } else {
                fail('unexpected retry: $count');
              }
            }),
        throwsA(isA<http.ClientException>()),
      );
    });

    test('second try succeeds', () async {
      var count = 0;
      expect(
        await const ExponentialRetry.onCodes([
          Code.unavailable,
        ], initialDelay: Duration()).run(() async {
          ++count;
          if (count == 1) {
            throw http.ClientException('transport failure');
          } else if (count == 2) {
            return 5;
          } else {
            fail('unexpected retry: $count');
          }
        }),
        5,
      );
    });

    test('stops after maxRetries', () async {
      var count = 0;
      await expectLater(
        const NoDelayRetry.onCodes([Code.unavailable], maxRetries: 2).run<int>(
          () async {
            ++count;
            throw http.ClientException('transport failure');
          },
        ),
        throwsA(isA<http.ClientException>()),
      );
      expect(count, 3);
    });

    test('onCodes retries the given status codes', () async {
      const retry = NoDelayRetry.onCodes([Code.unavailable]);

      var count = 0;
      expect(
        await retry.run(() async {
          if (++count == 1) throw ServiceUnavailableException('503');
          return 5;
        }),
        5,
      );
      expect(count, 2);

      count = 0;
      await expectLater(
        retry.run<int>(() async {
          ++count;
          throw InternalServerErrorException('500');
        }),
        throwsA(isA<InternalServerErrorException>()),
      );
      expect(count, 1);
    });

    test('retries the errors that retryIf accepts', () async {
      var count = 0;
      expect(
        await NoDelayRetry(retryIf: (e) => e is BadRequestException).run(
          () async {
            if (++count == 1) throw BadRequestException('bad request');
            return 5;
          },
        ),
        5,
      );
      expect(count, 2);
    });

    test('does not retry the errors that retryIf rejects', () async {
      var count = 0;
      await expectLater(
        NoDelayRetry(retryIf: (e) => e is BadRequestException).run<int>(
          () async {
            ++count;
            throw http.ClientException('transport failure');
          },
        ),
        throwsA(isA<http.ClientException>()),
      );
      expect(count, 1);
    });

    test('never retries an Error', () async {
      var count = 0;
      await expectLater(
        NoDelayRetry(retryIf: (_) => true).run<int>(() async {
          ++count;
          throw StateError('bug');
        }),
        throwsStateError,
      );
      expect(count, 1);
    });

    test('stops after maxRetryInterval', () {
      fakeAsync((async) {
        var count = 0;
        expect(
          const ExponentialRetry.onCodes([
            Code.unavailable,
          ], maxRetryInterval: Duration(seconds: 10)).run<int>(() async {
            ++count;
            throw http.ClientException('transport failure');
          }),
          throwsA(isA<http.ClientException>()),
        );
        // No retry starts later than `maxRetryInterval` plus the longest wait
        // between retries, which is 60 seconds by default.
        async.elapse(const Duration(minutes: 2));
        expect(count, greaterThan(1));
        expect(
          async.pendingTimersDebugString,
          isEmpty,
          reason: 'there should be no more retries',
        );
      });
    });

    test('measures maxRetryInterval with the clock of the current zone', () {
      fakeAsync((async) {
        final delays = const ExponentialRetry.onCodes([
          Code.unavailable,
        ], maxRetryInterval: Duration(seconds: 3)).delays().iterator;

        expect(delays.moveNext(), isTrue);
        async.elapse(const Duration(seconds: 4));
        expect(delays.moveNext(), isFalse);
      });
    });

    test('keeps using the starting zone clock if iterated in another zone', () {
      var time = DateTime(2026);
      final delays = withClock(
        Clock(() => time),
        () => const ExponentialRetry.onCodes([
          Code.unavailable,
        ], maxRetryInterval: Duration(seconds: 3)).delays().iterator,
      );

      withClock(Clock.fixed(DateTime(2030)), () {
        expect(delays.moveNext(), isTrue);
        time = time.add(const Duration(seconds: 4));
        expect(delays.moveNext(), isFalse);
      });
    });

    test('toString includes the retryable codes', () {
      expect(
        const ExponentialRetry.onCodes([
          Code.deadlineExceeded,
          Code.unavailable,
        ]).toString(),
        startsWith(
          'ExponentialRetry(retryableCodes: [DEADLINE_EXCEEDED, UNAVAILABLE], ',
        ),
      );
    });
  });
}

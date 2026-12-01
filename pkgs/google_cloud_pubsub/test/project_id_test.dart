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

@TestOn('vm')
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:google_cloud_pubsub/google_cloud_pubsub.dart';
import 'package:google_cloud_pubsub/src/generated/google/pubsub/v1/pubsub.pb.dart'
    as generated;
import 'package:grpc/grpc.dart' as grpc;
import 'package:protobuf/well_known_types/google/protobuf/empty.pb.dart'
    as protobuf;
import 'package:protobuf/well_known_types/google/protobuf/timestamp.pb.dart'
    as pb_ts;
import 'package:test/test.dart';

import 'test_utils.dart';

class _RecordingSubscriberFake extends FakeSubscriberClient {
  final List<generated.Subscription> createdSubscriptions = [];
  final List<generated.DeleteSubscriptionRequest> deletedSubscriptions = [];
  final List<generated.PullRequest> pullRequests = [];
  final List<List<generated.StreamingPullRequest>> streamingRequests = [];
  final List<StreamController<generated.StreamingPullResponse>>
  streamingControllers = [];

  @override
  grpc.ResponseFuture<generated.Subscription> createSubscription(
    generated.Subscription request, {
    grpc.CallOptions? options,
  }) {
    createdSubscriptions.add(request);
    return super.createSubscription(request, options: options);
  }

  @override
  grpc.ResponseFuture<protobuf.Empty> deleteSubscription(
    generated.DeleteSubscriptionRequest request, {
    grpc.CallOptions? options,
  }) {
    deletedSubscriptions.add(request);
    return FakeResponseFuture(Future.value(protobuf.Empty()));
  }

  @override
  grpc.ResponseFuture<generated.PullResponse> pull(
    generated.PullRequest request, {
    grpc.CallOptions? options,
  }) {
    pullRequests.add(request);
    final response = generated.PullResponse()
      ..receivedMessages.add(
        generated.ReceivedMessage()
          ..ackId = 'pulled-ack'
          ..message = (generated.PubsubMessage()
            ..messageId = 'pulled-msg'
            ..data = [7, 8, 9]
            ..publishTime = pb_ts.Timestamp.fromDateTime(
              DateTime.utc(2026, 1, 1),
            )),
      );
    return FakeResponseFuture(Future.value(response));
  }

  @override
  grpc.ResponseStream<generated.StreamingPullResponse> streamingPull(
    Stream<generated.StreamingPullRequest> request, {
    grpc.CallOptions? options,
  }) {
    final controller = StreamController<generated.StreamingPullResponse>();
    final recorded = <generated.StreamingPullRequest>[];
    streamingControllers.add(controller);
    streamingRequests.add(recorded);
    request.listen(
      recorded.add,
      onError: (_) {},
      onDone: () {
        if (!controller.isClosed) unawaited(controller.close());
      },
    );
    return FakeResponseStream(controller.stream);
  }
}

Exception _discoveryFailure() =>
    const FormatException('project discovery failed');

void main() {
  group('projectId discovery and resource naming', () {
    late FakePublisherClient fakePublisher;
    late _RecordingSubscriberFake fakeSubscriber;

    setUp(() {
      fakePublisher = FakePublisherClient();
      fakeSubscriber = _RecordingSubscriberFake();
    });

    test(
      'explicit projectId resolves synchronously and validates format',
      () async {
        expect(() => PubSub(projectId: ''), throwsArgumentError);
        expect(() => PubSub(projectId: 'bad/project'), throwsArgumentError);
        expect(
          () => PubSub.testing(projectId: '', channel: FakeClientChannel()),
          throwsArgumentError,
        );
        expect(
          () => PubSub.testing(
            projectId: 'bad/project',
            channel: FakeClientChannel(),
          ),
          throwsArgumentError,
        );

        final client = PubSub.testing(
          projectId: 'explicit-project',
          channel: FakeClientChannel(),
          publisherClient: fakePublisher,
          subscriberClient: fakeSubscriber,
        );
        addTearDown(client.close);

        expect(await client.projectId(), 'explicit-project');

        final topic = client.topic('orders');
        expect(topic.id, 'orders');
        expect(await topic.name(), 'projects/explicit-project/topics/orders');

        final subscription = client.subscription('orders-sub');
        expect(subscription.id, 'orders-sub');
        expect(
          await subscription.name(),
          'projects/explicit-project/subscriptions/orders-sub',
        );

        expect(() => client.topic(''), throwsArgumentError);
        expect(() => client.topic('bad/topic'), throwsArgumentError);
        expect(() => client.subscription(''), throwsArgumentError);
        expect(() => client.subscription('bad/sub'), throwsArgumentError);
      },
    );

    test(
      'defaultProjectId is lazy, skipped for qualified names, and cached once '
      'resolved',
      () async {
        var discoveryCalls = 0;
        final projectCompleter = Completer<String>();
        final client = PubSub.testing(
          defaultProjectId: () {
            discoveryCalls++;
            return projectCompleter.future;
          },
          channel: FakeClientChannel(),
          publisherClient: fakePublisher,
          subscriberClient: fakeSubscriber,
        );
        addTearDown(client.close);

        // Constructing unqualified handles and using qualified handles does not
        // trigger project discovery.
        final unqualifiedTopic = client.topic('events');
        final unqualifiedSub = client.subscription('events-sub');
        expect(unqualifiedTopic.id, 'events');
        expect(unqualifiedSub.id, 'events-sub');
        expect(discoveryCalls, 0);

        final crossProjectTopic = client.topicName(
          'projects/other-project/topics/shared',
        );
        expect(crossProjectTopic.id, 'shared');
        expect(
          await crossProjectTopic.name(),
          'projects/other-project/topics/shared',
        );
        await crossProjectTopic.publish([1, 2, 3]);
        await crossProjectTopic.close();
        expect(discoveryCalls, 0);

        // Concurrent calls on unqualified resources share a single discovery.
        final resultsFuture = Future.wait([
          client.projectId(),
          unqualifiedTopic.name(),
          unqualifiedSub.name(),
          unqualifiedTopic.publish([4, 5, 6]),
          unqualifiedSub.pull(),
        ]);
        expect(discoveryCalls, 1);

        projectCompleter.complete('discovered-project');
        final results = await resultsFuture;
        await unqualifiedTopic.close();
        await unqualifiedSub.close();

        expect(results[0], 'discovered-project');
        expect(results[1], 'projects/discovered-project/topics/events');
        expect(
          results[2],
          'projects/discovered-project/subscriptions/events-sub',
        );
        expect(
          fakePublisher.recordedRequests.last.topic,
          'projects/discovered-project/topics/events',
        );
        expect(
          fakeSubscriber.pullRequests.single.subscription,
          'projects/discovered-project/subscriptions/events-sub',
        );

        // Subsequent operations reuse the cached project ID without re-running
        // discovery.
        final anotherTopic = client.topic('second');
        expect(
          await anotherTopic.name(),
          'projects/discovered-project/topics/second',
        );
        expect(discoveryCalls, 1);
      },
    );

    test('enforces maxBytes on Topic and Subscription batches buffered before '
        'projectId resolves', () async {
      const limit = 250;
      final projectCompleter = Completer<String>();
      final client = PubSub.testing(
        defaultProjectId: () => projectCompleter.future,
        channel: FakeClientChannel(),
        publisherClient: fakePublisher,
        subscriberClient: fakeSubscriber,
      );
      addTearDown(client.close);

      final topic = client.topic(
        'sized-topic',
        publishSettings: PublishSettings(
          batching: BatchingSettings(
            maxMessages: 1000,
            maxBytes: limit,
            maxDelay: const Duration(seconds: 10),
          ),
        ),
      );
      final subscription = client.subscription(
        'sized-sub',
        ackSettings: AckSettings(
          batching: BatchingSettings(
            maxMessages: 1000,
            maxBytes: limit,
            maxDelay: const Duration(seconds: 10),
          ),
        ),
      );

      final publishFutures = [
        for (var i = 0; i < 20; i++)
          topic.publish(Uint8List(30), attributes: {'k': 'v-$i'}),
      ];
      for (var i = 0; i < 20; i++) {
        final msg = ReceivedMessage(
          ackId: 'ack-${'x' * 30}-$i',
          messageId: 'm-$i',
          publishTime: DateTime.utc(2026, 1, 1),
          message: Message(data: const [1]),
        );
        subscription
          ..acknowledge(msg)
          ..modifyAckDeadline(msg, 300);
      }

      // Resolve with a long project ID so baseSize significantly reduces room
      // per batch.
      projectCompleter.complete('long-discovered-project-id-123456');

      await topic.close();
      await Future.wait(publishFutures);
      await subscription.close();

      expect(fakePublisher.recordedRequests.length, greaterThan(1));
      for (final request in fakePublisher.recordedRequests) {
        expect(request.writeToBuffer().length, lessThanOrEqualTo(limit));
      }

      expect(fakeSubscriber.recordedAckRequests.length, greaterThan(1));
      for (final request in fakeSubscriber.recordedAckRequests) {
        expect(request.writeToBuffer().length, lessThanOrEqualTo(limit));
      }

      expect(fakeSubscriber.recordedModifyAckRequests.length, greaterThan(1));
      for (final request in fakeSubscriber.recordedModifyAckRequests) {
        expect(request.writeToBuffer().length, lessThanOrEqualTo(limit));
      }
    });

    test(
      'surfaces discovery failure and recovers if a later call succeeds',
      () async {
        var attempts = 0;
        final client = PubSub.testing(
          defaultProjectId: () async {
            attempts++;
            if (attempts <= 3) {
              throw _discoveryFailure();
            }
            return 'recovered-project';
          },
          channel: FakeClientChannel(),
          publisherClient: fakePublisher,
          subscriberClient: fakeSubscriber,
        );
        addTearDown(client.close);

        final topic = client.topic('retryable-topic');
        final subscription = client.subscription('retryable-sub');

        // Attempt 1: projectId() / publish failure surfaces on publish future,
        // not Topic.close().
        final failedPublish = topic.publish([1]);
        await expectLater(failedPublish, throwsFormatException);
        expect(attempts, 1);

        // Attempt 2: fire-and-forget ack suppresses Exception cleanly.
        subscription.acknowledge(
          ReceivedMessage(
            ackId: 'ack-1',
            messageId: 'm-1',
            publishTime: DateTime.utc(2026, 1, 1),
            message: Message(data: const [1]),
          ),
        );
        await Future<void>.delayed(const Duration(milliseconds: 20));
        expect(attempts, 2);

        // Attempt 3: streamingPull emits the discovery error and closes.
        await expectLater(
          subscription.streamingPull(),
          emitsInOrder([emitsError(isFormatException), emitsDone]),
        );
        expect(attempts, 3);

        // Attempt 4: transient issue resolved; same client/topic/subscription
        // succeed and cache the discovered project ID.
        expect(await topic.publish([2]), 'msg-0');
        await topic.close();
        expect(await subscription.pull(), hasLength(1));
        await subscription.close();
        expect(await client.projectId(), 'recovered-project');
        expect(attempts, 4);
      },
    );

    test('closing PubSub while projectId discovery is pending fails operations '
        'with StateError', () async {
      final projectCompleter = Completer<String>();
      final client = PubSub.testing(
        defaultProjectId: () => projectCompleter.future,
        channel: FakeClientChannel(),
        publisherClient: fakePublisher,
        subscriberClient: fakeSubscriber,
      );

      final topic = client.topic('pending-topic');
      final subscription = client.subscription('pending-sub');
      final openStreamSub = client.subscription('open-stream-sub');

      final publishFuture = topic.publish([1]);
      subscription.acknowledge(
        ReceivedMessage(
          ackId: 'ack-1',
          messageId: 'm-1',
          publishTime: DateTime.utc(2026, 1, 1),
          message: Message(data: const [1]),
        ),
      );
      final closedSubStreamDone = Completer<void>();
      subscription.streamingPull().listen(
        (_) {},
        onDone: closedSubStreamDone.complete,
      );

      final openStreamErrors = <Object>[];
      final openStreamDone = Completer<void>();
      openStreamSub.streamingPull().listen(
        (_) {},
        onError: openStreamErrors.add,
        onDone: openStreamDone.complete,
      );

      final publishExpectation = expectLater(publishFuture, throwsStateError);
      await client.close();
      final subCloseExpectation = expectLater(
        subscription.close(),
        throwsStateError,
      );
      projectCompleter.completeError(_discoveryFailure());

      await topic.close();
      await publishExpectation;
      await subCloseExpectation;
      await closedSubStreamDone.future;
      await openStreamDone.future;
      expect(openStreamErrors, [isStateError]);
    });

    test(
      'discovered projectId with invalid format throws FormatException for all '
      'concurrent callers and resets cache',
      () async {
        var callCount = 0;
        var projectCompleter = Completer<String>();
        final client = PubSub.testing(
          defaultProjectId: () {
            callCount++;
            if (callCount == 2) {
              throw StateError('synchronous failure');
            }
            return projectCompleter.future;
          },
          channel: FakeClientChannel(),
          publisherClient: fakePublisher,
          subscriberClient: fakeSubscriber,
        );
        addTearDown(client.close);

        final topic = client.topic('orders');
        final subscription = client.subscription('orders-sub');

        // Start three concurrent callers before discovery completes so both the
        // initial caller and followers awaiting the shared future are tested.
        final f1 = expectLater(client.projectId(), throwsFormatException);
        final f2 = expectLater(topic.name(), throwsFormatException);
        final f3 = expectLater(subscription.name(), throwsFormatException);
        projectCompleter.complete('invalid/project');
        await Future.wait([f1, f2, f3]);

        // Synchronous throw from defaultProjectId also clears `_projectId`.
        await expectLater(client.projectId(), throwsStateError);

        // Next attempt with a valid project ID succeeds.
        projectCompleter = Completer<String>()..complete('valid-project');
        expect(await topic.name(), 'projects/valid-project/topics/orders');
      },
    );

    test('streamingPull connects after async projectId resolution', () async {
      final projectCompleter = Completer<String>();
      final client = PubSub.testing(
        defaultProjectId: () => projectCompleter.future,
        channel: FakeClientChannel(),
        publisherClient: fakePublisher,
        subscriberClient: fakeSubscriber,
      );
      addTearDown(client.close);

      final subscription = client.subscription('stream-sub');
      final received = <List<int>>[];
      final sub = subscription.streamingPull().listen(
        (msg) => received.add(msg.data),
      );

      expect(fakeSubscriber.streamingControllers, isEmpty);
      projectCompleter.complete('stream-project');
      await Future<void>.delayed(const Duration(milliseconds: 20));

      expect(fakeSubscriber.streamingControllers, hasLength(1));
      expect(
        fakeSubscriber.streamingRequests.single.first.subscription,
        'projects/stream-project/subscriptions/stream-sub',
      );

      fakeSubscriber.streamingControllers.single.add(
        generated.StreamingPullResponse()
          ..receivedMessages.add(
            generated.ReceivedMessage()
              ..ackId = 's-ack'
              ..message = (generated.PubsubMessage()
                ..messageId = 's-msg'
                ..data = [42]
                ..publishTime = pb_ts.Timestamp.fromDateTime(
                  DateTime.utc(2026, 1, 1),
                )),
          ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(received, [
        [42],
      ]);

      await sub.cancel();
      await subscription.close();
    });

    test(
      'PubSub() discovers projectId from GCE/Cloud Run metadata server and '
      'throws MetadataServerException when unavailable',
      timeout: const Timeout.factor(2),
      () async {
        final packageConfig = await Isolate.packageConfig;
        expect(packageConfig, isNotNull);

        final okServer = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(okServer.close);
        okServer.listen((request) async {
          if (request.uri.path == '/computeMetadata/v1/project/project-id' &&
              request.headers.value('Metadata-Flavor') == 'Google') {
            request.response
              ..statusCode = HttpStatus.ok
              ..write('cloud-run-project-42');
          } else {
            request.response
              ..statusCode = HttpStatus.notFound
              ..write('not found');
          }
          await request.response.close();
        });

        final errServer = await HttpServer.bind(
          InternetAddress.loopbackIPv4,
          0,
        );
        addTearDown(errServer.close);
        errServer.listen((request) async {
          request.response
            ..statusCode = HttpStatus.notFound
            ..write('not found');
          await request.response.close();
        });

        final scriptDir = await Directory.systemTemp.createTemp('pubsub_proj_');
        addTearDown(() => scriptDir.delete(recursive: true));
        final scriptFile = File('${scriptDir.path}/check_pubsub.dart');
        await scriptFile.writeAsString('''
import 'package:google_cloud/google_cloud.dart';
import 'package:google_cloud_pubsub/google_cloud_pubsub.dart';

Future<void> main(List<String> args) async {
  final mode = args.single;
  final pubSub = PubSub();
  try {
    if (mode == 'error') {
      try {
        await pubSub.topic('notes').name();
        throw StateError('Expected MetadataServerException');
      } on MetadataServerException {
        print('caught MetadataServerException');
      }
    } else {
      print(await pubSub.topic('notes').name());
    }
  } finally {
    await pubSub.close();
  }
}
''');

        Future<ProcessResult> runCheck(int port, String mode) => Process.run(
          Platform.resolvedExecutable,
          ['--packages=${packageConfig!.toFilePath()}', scriptFile.path, mode],
          environment: {
            'GCE_METADATA_HOST': '127.0.0.1:$port',
            'PATH': '',
            'HOME': scriptDir.path,
            'APPDATA': scriptDir.path,
          },
          includeParentEnvironment: false,
        );

        final results = await Future.wait([
          runCheck(okServer.port, 'ok'),
          runCheck(errServer.port, 'error'),
        ]);

        expect(results[0].exitCode, 0, reason: '${results[0].stderr}');
        expect(
          LineSplitter.split('${results[0].stdout}').last,
          'projects/cloud-run-project-42/topics/notes',
        );

        expect(results[1].exitCode, 0, reason: '${results[1].stderr}');
        expect(
          LineSplitter.split('${results[1].stdout}').last,
          'caught MetadataServerException',
        );
      },
    );

    test(
      'PubSub() works with no arguments against emulator',
      tags: ['firebase-emulator'],
      () async {
        final client = PubSub();
        addTearDown(client.close);

        expect(await client.projectId(), isNotEmpty);
        final topic = await client
            .topic(testResourceName('no-arg-topic'))
            .create();
        addTearDown(topic.delete);
        expect(
          await topic.name(),
          'projects/${await client.projectId()}/topics/${topic.id}',
        );
      },
    );
  });
}

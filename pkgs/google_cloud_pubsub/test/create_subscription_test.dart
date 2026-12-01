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
@Tags(['firebase-emulator', 'google-cloud'])
library;

import 'package:google_cloud_pubsub/google_cloud_pubsub.dart';
import 'package:test/test.dart';

import 'test_utils.dart';

void main() {
  group('createSubscription', () {
    late PubSub client;

    setUp(() async {
      client = await createClient();
    });

    tearDown(() async {
      await client.close();
    });

    test('create existing subscription throws ConflictException', () async {
      final topicName = testResourceName('test-topic');
      final subscriptionName = testResourceName('test-sub');
      final topic = client.topic(topicName);
      final subscription = client.subscription(subscriptionName);

      await topic.create();
      addTearDown(() async => await topic.delete());
      final qualifiedTopicName = await topic.name();
      await subscription.create(topic: qualifiedTopicName);
      addTearDown(() async => await subscription.delete());

      expect(
        () => subscription.create(topic: qualifiedTopicName),
        throwsA(isA<ConflictException>()),
      );
    }, retry: isEmulator ? 3 : 0);

    test('create subscription for non-existent topic throws '
        'NotFoundException', () async {
      final subscriptionName = testResourceName('test-sub');
      final subscription = client.subscription(subscriptionName);
      final nonExistentTopic = await client.topic('non-existent-topic').name();

      expect(
        () => subscription.create(topic: nonExistentTopic),
        throwsA(isA<NotFoundException>()),
      );
    });
  });
}

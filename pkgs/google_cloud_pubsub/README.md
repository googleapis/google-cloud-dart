[![pub package](https://img.shields.io/pub/v/google_cloud_pubsub.svg)](https://pub.dev/packages/google_cloud_pubsub)
[![package publisher](https://img.shields.io/pub/publisher/google_cloud_pubsub.svg)](https://pub.dev/packages/google_cloud_pubsub/publisher)

A Dart client for Google Cloud Pub/Sub.

> [!NOTE]
> This package is currently experimental and published under the
> [labs.dart.dev](https://dart.dev/dart-team-packages) pub publisher in order
> to solicit feedback.
>
> For packages in the labs.dart.dev publisher we generally plan to either
> graduate the package into a supported publisher (dart.dev, tools.dart.dev)
> after a period of feedback and iteration, or discontinue the package.
> These packages have a much higher expected rate of API and breaking changes.
>
> Your feedback is valuable and will help us evolve this package. For general
> feedback, suggestions, and comments, please file an issue in the
> [bug tracker](https://github.com/googleapis/google-cloud-dart/issues).

## Using Google Cloud PubSub

All access to Google Cloud Pub/Sub is made through the `PubSub` class.

```dart @example example/example.dart#main
import 'dart:convert';
import 'package:google_cloud_pubsub/google_cloud_pubsub.dart';

void main() async {
  // By default, `PubSub` authenticates using Application Default Credentials
  // (ADC) and discovers the Google Cloud project ID from the environment.
  final pubSub = PubSub();

  // Create a topic (with optional batching and retry settings).
  final topic = await pubSub
      .topic(
        'put-your-topic-name-here',
        publishSettings: PublishSettings(
          batching: BatchingSettings(
            maxMessages: 100,
            maxDelay: const Duration(milliseconds: 10),
          ),
        ),
      )
      .create();
  final topicName = await topic.name();

  // Create a subscription to that topic.
  final subscription = await pubSub
      .subscription(
        'put-your-subscription-name-here',
        ackSettings: AckSettings(
          batching: BatchingSettings(
            maxDelay: const Duration(milliseconds: 50),
          ),
        ),
      )
      .create(topic: topicName);

  // Publish a message. This is automatically batched and retried.
  await topic.publish(utf8.encode('message 1'));

  // Pull messages from the subscription.
  final messages = await subscription.pull(maxMessages: 1);

  for (final receivedMessage in messages) {
    print('Received message: ${utf8.decode(receivedMessage.data)}');

    // Acknowledge the message in the background.
    subscription.acknowledge(receivedMessage);
  }

  // Or receive messages continuously via streaming pull.
  await topic.publish(utf8.encode('message 2'));
  await for (final message
      in subscription.streamingPull(maxConcurrentStreams: 2).take(1)) {
    print('Streamed message: ${utf8.decode(message.data)}');
    await message.acknowledge();
  }

  print(
    'Your topic is available at:\n'
    'https://pubsub.googleapis.com/v1/$topicName',
  );

  // Clean up and flush any pending batches.
  await subscription.close();
  await topic.close();

  await subscription.delete();
  await topic.delete();

  await pubSub.close();
}
```

> [!NOTE]
> You must [set up authentication][] before using this package outside of 
> Google Cloud.

[set up authentication]: https://docs.cloud.google.com/pubsub/docs/reference/libraries#authentication

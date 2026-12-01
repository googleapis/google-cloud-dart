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

import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:google_cloud_pubsub/google_cloud_pubsub.dart';
import 'package:test/test.dart';

import 'test_utils.dart';

class _FakeAuthenticator extends BaseAuthenticator {
  @override
  Future<void> obtainAccessCredentials(String uri) async {}
}

void main() {
  group('PubSub projectId construction and discovery', () {
    test('PubSub.testing requires valid explicit projectId synchronously', () {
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
      );
      addTearDown(client.close);

      expect(client.projectId, 'explicit-project');
      final topic = client.topic('orders');
      expect(topic.id, 'orders');
      expect(topic.name, 'projects/explicit-project/topics/orders');

      final subscription = client.subscription('orders-sub');
      expect(subscription.id, 'orders-sub');
      expect(
        subscription.name,
        'projects/explicit-project/subscriptions/orders-sub',
      );
    });

    test(
      'PubSub.create uses explicit projectId without calling computeProjectId '
      'and resolves default authenticator up front',
      () async {
        await expectLater(PubSub.create(projectId: ''), throwsArgumentError);
        await expectLater(
          PubSub.create(projectId: 'bad/project'),
          throwsArgumentError,
        );

        final explicitAuthClient = await PubSub.create(
          projectId: 'explicit-project',
          authenticator: _FakeAuthenticator(),
        );
        addTearDown(explicitAuthClient.close);
        expect(explicitAuthClient.projectId, 'explicit-project');

        var computeCalls = 0;
        var defaultAuthCalls = 0;
        final client = await PubSub.createForTesting(
          projectId: 'explicit-project',
          computeProjectId: () async {
            computeCalls++;
            return 'unused';
          },
          defaultAuthenticator: () async {
            defaultAuthCalls++;
            return _FakeAuthenticator();
          },
          channel: FakeClientChannel(),
        );
        addTearDown(client.close);

        expect(client.projectId, 'explicit-project');
        expect(computeCalls, 0);
        expect(defaultAuthCalls, 1);

        // Explicit authenticator skips defaultAuthenticator.
        final withExplicitAuth = await PubSub.createForTesting(
          projectId: 'explicit-project',
          computeProjectId: () async => 'unused',
          defaultAuthenticator: () async {
            defaultAuthCalls++;
            return _FakeAuthenticator();
          },
          authenticator: _FakeAuthenticator(),
          channel: FakeClientChannel(),
        );
        addTearDown(withExplicitAuth.close);
        expect(defaultAuthCalls, 1);

        // Failures loading default credentials surface directly from create.
        await expectLater(
          PubSub.createForTesting(
            projectId: 'explicit-project',
            computeProjectId: () async => 'unused',
            defaultAuthenticator: () async =>
                throw const FileSystemException('missing credentials file'),
            channel: FakeClientChannel(),
          ),
          throwsA(isA<FileSystemException>()),
        );
      },
    );

    test(
      'PubSub.create falls back to test-project or GOOGLE_CLOUD_PROJECT on '
      'emulator without calling computeProjectId or defaultAuthenticator',
      () async {
        var computeCalls = 0;
        var defaultAuthCalls = 0;
        final defaultEmuClient = await PubSub.createForTesting(
          emulatorHost: Uri.parse('http://127.0.0.1:8085'),
          computeProjectId: () async {
            computeCalls++;
            return 'unused';
          },
          defaultAuthenticator: () async {
            defaultAuthCalls++;
            return _FakeAuthenticator();
          },
          channel: FakeClientChannel(),
        );
        addTearDown(defaultEmuClient.close);
        expect(defaultEmuClient.projectId, 'test-project');

        final envEmuClient = await PubSub.createForTesting(
          emulatorHost: Uri.parse('http://127.0.0.1:8085'),
          environmentProjectId: 'custom-emu-project',
          computeProjectId: () async {
            computeCalls++;
            return 'unused';
          },
          defaultAuthenticator: () async {
            defaultAuthCalls++;
            return _FakeAuthenticator();
          },
          channel: FakeClientChannel(),
        );
        addTearDown(envEmuClient.close);
        expect(envEmuClient.projectId, 'custom-emu-project');
        expect(computeCalls, 0);
        expect(defaultAuthCalls, 0);

        await expectLater(
          PubSub.createForTesting(
            emulatorHost: Uri.parse('http://127.0.0.1:8085'),
            environmentProjectId: 'bad/project',
            computeProjectId: () async => 'unused',
            channel: FakeClientChannel(),
          ),
          throwsFormatException,
        );
      },
    );

    test(
      'PubSub.create discovers projectId via environment or computeProjectId '
      'and validates format',
      () async {
        var computeCalls = 0;
        final fromEnv = await PubSub.createForTesting(
          environmentProjectId: 'env-project',
          computeProjectId: () async {
            computeCalls++;
            return 'computed-project';
          },
          channel: FakeClientChannel(),
        );
        addTearDown(fromEnv.close);
        expect(fromEnv.projectId, 'env-project');
        expect(computeCalls, 0);

        final fromComputed = await PubSub.createForTesting(
          computeProjectId: () async {
            computeCalls++;
            return 'computed-project';
          },
          channel: FakeClientChannel(),
        );
        addTearDown(fromComputed.close);
        expect(fromComputed.projectId, 'computed-project');
        expect(
          fromComputed.topic('events').name,
          'projects/computed-project/topics/events',
        );
        expect(computeCalls, 1);

        await expectLater(
          PubSub.createForTesting(
            computeProjectId: () async => 'invalid/project',
            channel: FakeClientChannel(),
          ),
          throwsFormatException,
        );
        await expectLater(
          PubSub.createForTesting(
            computeProjectId: () async => '',
            channel: FakeClientChannel(),
          ),
          throwsFormatException,
        );
      },
    );

    test(
      'PubSub.create() discovers projectId from GCE/Cloud Run metadata server '
      'and throws MetadataServerException when unavailable',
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
  if (mode == 'error') {
    try {
      final pubSub = await PubSub.create();
      await pubSub.close();
      throw StateError('Expected MetadataServerException');
    } on MetadataServerException {
      print('caught MetadataServerException');
    }
  } else {
    final pubSub = await PubSub.create();
    try {
      print(pubSub.topic('notes').name);
    } finally {
      await pubSub.close();
    }
  }
}
''');

        Future<ProcessResult> runCheck(int port, String mode) => Process.run(
          Platform.resolvedExecutable,
          ['--packages=${packageConfig!.toFilePath()}', scriptFile.path, mode],
          environment: {
            if (Platform.isWindows)
              for (final key in ['SystemRoot', 'SystemDrive', 'TEMP', 'TMP'])
                key: ?Platform.environment[key],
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
      'PubSub.create() works with no arguments against emulator',
      tags: ['firebase-emulator'],
      () async {
        final client = await PubSub.create();
        addTearDown(client.close);

        expect(client.projectId, isNotEmpty);
        final topic = await client
            .topic(testResourceName('no-arg-topic'))
            .create();
        addTearDown(topic.delete);
        expect(topic.name, 'projects/${client.projectId}/topics/${topic.id}');
      },
    );
  });
}

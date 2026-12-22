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

    test('PubSub.create validates explicit projectId', () async {
      await expectLater(PubSub.create(projectId: ''), throwsArgumentError);
      await expectLater(
        PubSub.create(projectId: 'bad/project'),
        throwsArgumentError,
      );

      final client = await PubSub.create(
        projectId: 'explicit-project',
        authenticator: _FakeAuthenticator(),
      );
      addTearDown(client.close);

      expect(client.projectId, 'explicit-project');
      expect(
        client.topic('orders').name,
        'projects/explicit-project/topics/orders',
      );
      expect(
        client.subscription('orders-sub').name,
        'projects/explicit-project/subscriptions/orders-sub',
      );
    });

    test(
      'PubSub.create discovers projectId and loads default credentials across '
      'emulator, environment, ADC, and metadata server',
      timeout: const Timeout.factor(2),
      () async {
        final packageConfig = await Isolate.packageConfig;
        expect(packageConfig, isNotNull);

        Future<HttpServer> startMetadataServer(
          String? projectIdResponse,
        ) async {
          final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
          addTearDown(server.close);
          server.listen((request) async {
            if (projectIdResponse != null &&
                request.uri.path == '/computeMetadata/v1/project/project-id' &&
                request.headers.value('Metadata-Flavor') == 'Google') {
              request.response
                ..statusCode = HttpStatus.ok
                ..write(projectIdResponse);
            } else {
              request.response
                ..statusCode = HttpStatus.notFound
                ..write('not found');
            }
            await request.response.close();
          });
          return server;
        }

        final okServer = await startMetadataServer('cloud-run-project-42');
        final badProjectServer = await startMetadataServer('invalid/project');
        final errServer = await startMetadataServer(null);

        final scriptDir = await Directory.systemTemp.createTemp('pubsub_proj_');
        addTearDown(() => scriptDir.delete(recursive: true));
        final scriptFile = File('${scriptDir.path}/check_pubsub.dart');
        final dillFile = File('${scriptDir.path}/check_pubsub.dill');

        await scriptFile.writeAsString('''
import 'package:google_cloud_pubsub/google_cloud_pubsub.dart';

class _FakeAuth extends BaseAuthenticator {
  @override
  Future<void> obtainAccessCredentials(String uri) async {}
}

Future<void> _expectThrows<E extends Object>(
  Future<PubSub> Function() action,
) async {
  try {
    final client = await action();
    await client.close();
  } on E {
    return;
  }
  throw StateError('Expected \$E');
}

Future<void> main(List<String> args) async {
  switch (args.single) {
    case 'emulator-default':
      // Emulator falls back to test-project and skips computeProjectId and ADC.
      final emu = await PubSub.create();
      try {
        if (emu.projectId != 'test-project') {
          throw StateError('Unexpected projectId: \${emu.projectId}');
        }
      } finally {
        await emu.close();
      }
      // Explicit apiEndpoint overrides PUBSUB_EMULATOR_HOST.
      await _expectThrows<MetadataServerException>(
        () => PubSub.create(apiEndpoint: 'us-east1-pubsub.googleapis.com'),
      );
      print('ok:emulator-default');

    case 'emulator-env':
      final emu = await PubSub.create();
      try {
        print(emu.projectId);
      } finally {
        await emu.close();
      }

    case 'emulator-bad-project':
      await _expectThrows<FormatException>(PubSub.create);
      print('ok:emulator-bad-project');

    case 'env-project':
      final client = await PubSub.create();
      try {
        print(client.projectId);
      } finally {
        await client.close();
      }

    case 'metadata-ok':
      final client = await PubSub.create();
      try {
        print(client.topic('notes').name);
      } finally {
        await client.close();
      }

    case 'metadata-bad-project':
      await _expectThrows<FormatException>(PubSub.create);
      print('ok:metadata-bad-project');

    case 'errors-and-explicit-auth':
      await _expectThrows<MetadataServerException>(PubSub.create);
      await _expectThrows<Exception>(
        () => PubSub.create(projectId: 'explicit-project'),
      );
      final withAuth = await PubSub.create(
        projectId: 'explicit-project',
        authenticator: _FakeAuth(),
      );
      await withAuth.close();
      print('ok:errors-and-explicit-auth');

    default:
      throw StateError('Unknown mode: \${args.single}');
  }
}
''');

        final compileResult = await Process.run(Platform.resolvedExecutable, [
          'compile',
          'kernel',
          '--packages=${packageConfig!.toFilePath()}',
          scriptFile.path,
          '-o',
          dillFile.path,
        ]);
        expect(
          compileResult.exitCode,
          0,
          reason: '${compileResult.stdout}\n${compileResult.stderr}',
        );

        Future<String> runCase(
          String mode, {
          Map<String, String> extraEnv = const {},
        }) async {
          final result = await Process.run(
            Platform.resolvedExecutable,
            [dillFile.path, mode],
            environment: {
              if (Platform.isWindows)
                for (final key in ['SystemRoot', 'SystemDrive', 'TEMP', 'TMP'])
                  key: ?Platform.environment[key],
              'PATH': '',
              'HOME': scriptDir.path,
              'APPDATA': scriptDir.path,
              ...extraEnv,
            },
            includeParentEnvironment: false,
          );
          expect(
            result.exitCode,
            0,
            reason: 'mode=$mode:\n${result.stdout}\n${result.stderr}',
          );
          return LineSplitter.split('${result.stdout}').last;
        }

        final missingCredsPath = '${scriptDir.path}/missing_creds.json';
        final outputs = await Future.wait([
          runCase(
            'emulator-default',
            extraEnv: {
              'PUBSUB_EMULATOR_HOST': '127.0.0.1:8085',
              'GCE_METADATA_HOST': '127.0.0.1:${errServer.port}',
              'GOOGLE_APPLICATION_CREDENTIALS': missingCredsPath,
            },
          ),
          runCase(
            'emulator-env',
            extraEnv: {
              'PUBSUB_EMULATOR_HOST': '127.0.0.1:8085',
              'GOOGLE_CLOUD_PROJECT': 'custom-emu-project',
            },
          ),
          runCase(
            'emulator-bad-project',
            extraEnv: {
              'PUBSUB_EMULATOR_HOST': '127.0.0.1:8085',
              'GOOGLE_CLOUD_PROJECT': 'bad/project',
            },
          ),
          runCase(
            'env-project',
            extraEnv: {
              'GOOGLE_CLOUD_PROJECT': 'env-project',
              'GCE_METADATA_HOST': '127.0.0.1:${errServer.port}',
            },
          ),
          runCase(
            'metadata-ok',
            extraEnv: {'GCE_METADATA_HOST': '127.0.0.1:${okServer.port}'},
          ),
          runCase(
            'metadata-bad-project',
            extraEnv: {
              'GCE_METADATA_HOST': '127.0.0.1:${badProjectServer.port}',
            },
          ),
          runCase(
            'errors-and-explicit-auth',
            extraEnv: {
              'GCE_METADATA_HOST': '127.0.0.1:${errServer.port}',
              'GOOGLE_APPLICATION_CREDENTIALS': missingCredsPath,
            },
          ),
        ]);

        expect(outputs, [
          'ok:emulator-default',
          'custom-emu-project',
          'ok:emulator-bad-project',
          'env-project',
          'projects/cloud-run-project-42/topics/notes',
          'ok:metadata-bad-project',
          'ok:errors-and-explicit-auth',
        ]);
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

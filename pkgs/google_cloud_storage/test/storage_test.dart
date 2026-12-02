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

import 'package:google_cloud_storage/google_cloud_storage.dart';
import 'package:google_cloud_storage/src/client.dart';
import 'package:googleapis_auth/auth_io.dart' as auth;
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:test/test.dart';
import 'package:test_utils/cloud.dart';

import 'test_utils.dart';

void main() async {
  late Storage storage;

  group('storage constructors', () {
    group('with credentials', tags: ['google-cloud'], testOn: 'vm', () {
      test('no constuctor arguments', () async {
        storage = Storage();
        addTearDown(storage.close);

        // There is no easy way to verify that the project ID was used, other
        // than to create a bucket and assume that it is associated with the
        // correct project.
        await createBucketWithTearDown(storage, 'stg_no_args');
      });

      test('constructor with client', () async {
        Future<auth.AutoRefreshingAuthClient> authClient() async =>
            await auth.clientViaApplicationDefaultCredentials(
              scopes: [
                'https://www.googleapis.com/auth/cloud-platform',
                'https://www.googleapis.com/auth/devstorage.read_write',
              ],
            );
        final client = await authClient();

        storage = Storage(client: client);
        addTearDown(storage.close);

        // There is no easy way to verify that the project ID was used, other
        // than to create a bucket and assume that it is associated with the
        // correct project.
        await createBucketWithTearDown(storage, 'stg_w_cl');
      });

      test('constructor with future client', () async {
        Future<auth.AutoRefreshingAuthClient> authClient() async =>
            await auth.clientViaApplicationDefaultCredentials(
              scopes: [
                'https://www.googleapis.com/auth/cloud-platform',
                'https://www.googleapis.com/auth/devstorage.read_write',
              ],
            );
        final client = authClient();

        storage = Storage(client: client);
        addTearDown(storage.close);

        // There is no easy way to verify that the project ID was used, other
        // than to create a bucket and assume that it is associated with the
        // correct project.
        await createBucketWithTearDown(storage, 'stg_w_fut_cl');
      });

      test('constructor with project id', () async {
        storage = Storage(projectId: projectId);
        addTearDown(storage.close);

        // There is no easy way to verify that the project ID was used, other
        // than to create a bucket and assume that it is associated with the
        // correct project.
        await createBucketWithTearDown(storage, 'stg_w_proj_id');
      });

      test('constructor with client and project id', () async {
        Future<auth.AutoRefreshingAuthClient> authClient() async =>
            await auth.clientViaApplicationDefaultCredentials(
              scopes: [
                'https://www.googleapis.com/auth/cloud-platform',
                'https://www.googleapis.com/auth/devstorage.read_write',
              ],
            );
        final client = await authClient();

        storage = Storage(client: client, projectId: projectId);
        addTearDown(storage.close);

        // There is no easy way to verify that the project ID was used, other
        // than to create a bucket and assume that it is associated with the
        // correct project.
        await createBucketWithTearDown(storage, 'stg_w_cl_and_proj_id');
      });
    });

    test('noProject', () async {
      storage = Storage(client: http.Client(), projectId: Storage.noProject);
      addTearDown(storage.close);

      expect(
        await storage.downloadObject(
          // This is a public dataset.
          'apache-beam-samples',
          'shakespeare/kinglear.txt',
        ),
        hasLength(greaterThan(100)),
      );
    });

    test('noProject throws StateError on createBucket', () async {
      storage = Storage(client: http.Client(), projectId: Storage.noProject);
      addTearDown(storage.close);

      expect(
        () => storage.createBucket(BucketMetadata(name: 'dummy-bucket')),
        throwsStateError,
      );
    });

    test('noProject throws StateError on listBuckets', () async {
      storage = Storage(client: http.Client(), projectId: Storage.noProject);
      addTearDown(storage.close);

      await expectLater(
        storage.listBuckets(),
        emitsInOrder([emitsError(isA<StateError>()), emitsDone]),
      );
    });

    test('custom apiEndpoint with useAuthWithCustomEndpoint: false uses http '
        'and noProject by default', () async {
      late Uri actualUrl;
      final mockClient = MockClient((request) async {
        actualUrl = request.url;
        return http.Response('{"name": "b"}', 200);
      });

      storage = Storage(
        apiEndpoint: '127.0.0.1:9199',
        useAuthWithCustomEndpoint: false,
        client: mockClient,
      );
      addTearDown(storage.close);

      await storage.bucketMetadata('b');
      expect(actualUrl.scheme, 'http');
      expect(actualUrl.host, '127.0.0.1');
      expect(actualUrl.port, 9199);

      await expectLater(
        storage.createBucket(BucketMetadata(name: 'dummy-bucket')),
        throwsStateError,
      );
    });

    test(
      'custom apiEndpoint with useAuthWithCustomEndpoint: true uses https',
      () async {
        late Uri actualUrl;
        final mockClient = MockClient((request) async {
          actualUrl = request.url;
          return http.Response('{"name": "b"}', 200);
        });

        storage = Storage(
          apiEndpoint: 'storage.us-central1.rep.googleapis.com',
          useAuthWithCustomEndpoint: true,
          projectId: 'my-project',
          client: mockClient,
        );
        addTearDown(storage.close);

        await storage.bucketMetadata('b');
        expect(actualUrl.scheme, 'https');
        expect(actualUrl.host, 'storage.us-central1.rep.googleapis.com');
        expect(actualUrl.port, 443);
      },
    );
  });

  group('calculateClient', () {
    final explicitClient = MockClient((_) async => http.Response('', 200));
    final defaultClient = MockClient((_) async => http.Response('', 200));
    final unauthClient = MockClient((_) async => http.Response('', 200));

    Future<http.Client> run({
      http.Client? client,
      String? apiEndpoint,
      bool useAuthWithCustomEndpoint = true,
      String? emulatorHost,
    }) async => await calculateClient(
      client,
      apiEndpoint,
      useAuthWithCustomEndpoint,
      emulatorHost,
      defaultClient: () => defaultClient,
      unauthenticatedClient: () => unauthClient,
    );

    test('uses defaultClient when no options or emulator are set', () async {
      expect(await run(), same(defaultClient));
      expect(await run(useAuthWithCustomEndpoint: false), same(defaultClient));
    });

    test('uses unauthenticatedClient when STORAGE_EMULATOR_HOST is set and '
        'apiEndpoint is null', () async {
      expect(await run(emulatorHost: '127.0.0.1:9199'), same(unauthClient));
      expect(
        await run(
          emulatorHost: '127.0.0.1:9199',
          useAuthWithCustomEndpoint: false,
        ),
        same(unauthClient),
      );
    });

    test('uses unauthenticatedClient for custom apiEndpoint with '
        'useAuthWithCustomEndpoint: false (even without emulator)', () async {
      expect(
        await run(
          apiEndpoint: '127.0.0.1:9199',
          useAuthWithCustomEndpoint: false,
        ),
        same(unauthClient),
      );
      expect(
        await run(
          apiEndpoint: '127.0.0.1:9199',
          useAuthWithCustomEndpoint: false,
          emulatorHost: 'localhost:4443',
        ),
        same(unauthClient),
      );
    });

    test('uses defaultClient for custom apiEndpoint with '
        'useAuthWithCustomEndpoint: true (overriding emulator)', () async {
      expect(
        await run(
          apiEndpoint: 'storage.us-central1.rep.googleapis.com',
          useAuthWithCustomEndpoint: true,
        ),
        same(defaultClient),
      );
      expect(
        await run(
          apiEndpoint: 'storage.us-central1.rep.googleapis.com',
          useAuthWithCustomEndpoint: true,
          emulatorHost: '127.0.0.1:9199',
        ),
        same(defaultClient),
      );
    });

    test('explicit client always takes precedence', () async {
      for (final apiEndpoint in [null, '127.0.0.1:9199']) {
        for (final useAuth in [false, true]) {
          for (final emulatorHost in [null, '127.0.0.1:9199']) {
            expect(
              await run(
                client: explicitClient,
                apiEndpoint: apiEndpoint,
                useAuthWithCustomEndpoint: useAuth,
                emulatorHost: emulatorHost,
              ),
              same(explicitClient),
            );
          }
        }
      }
    });
  });

  group('calculateProjectId', () {
    Future<String> run({
      String? projectId,
      String? apiEndpoint,
      bool useAuthWithCustomEndpoint = true,
      String? emulatorHost,
    }) async => await calculateProjectId(
      projectId,
      apiEndpoint,
      useAuthWithCustomEndpoint,
      emulatorHost,
      defaultProject: () => 'default-project',
    );

    test('uses defaultProject when no options or emulator are set', () async {
      expect(await run(), 'default-project');
      expect(await run(useAuthWithCustomEndpoint: false), 'default-project');
    });

    test('uses noProject when STORAGE_EMULATOR_HOST is set and apiEndpoint is '
        'null', () async {
      expect(await run(emulatorHost: '127.0.0.1:9199'), Storage.noProject);
      expect(
        await run(
          emulatorHost: '127.0.0.1:9199',
          useAuthWithCustomEndpoint: false,
        ),
        Storage.noProject,
      );
    });

    test('uses noProject for custom apiEndpoint with '
        'useAuthWithCustomEndpoint: false', () async {
      expect(
        await run(
          apiEndpoint: '127.0.0.1:9199',
          useAuthWithCustomEndpoint: false,
        ),
        Storage.noProject,
      );
      expect(
        await run(
          apiEndpoint: '127.0.0.1:9199',
          useAuthWithCustomEndpoint: false,
          emulatorHost: 'localhost:4443',
        ),
        Storage.noProject,
      );
    });

    test('uses defaultProject for custom apiEndpoint with '
        'useAuthWithCustomEndpoint: true (overriding emulator)', () async {
      expect(
        await run(
          apiEndpoint: 'storage.us-central1.rep.googleapis.com',
          useAuthWithCustomEndpoint: true,
        ),
        'default-project',
      );
      expect(
        await run(
          apiEndpoint: 'storage.us-central1.rep.googleapis.com',
          useAuthWithCustomEndpoint: true,
          emulatorHost: '127.0.0.1:9199',
        ),
        'default-project',
      );
    });

    test('explicit projectId always takes precedence', () async {
      for (final apiEndpoint in [null, '127.0.0.1:9199']) {
        for (final useAuth in [false, true]) {
          for (final emulatorHost in [null, '127.0.0.1:9199']) {
            expect(
              await run(
                projectId: 'explicit-project',
                apiEndpoint: apiEndpoint,
                useAuthWithCustomEndpoint: useAuth,
                emulatorHost: emulatorHost,
              ),
              'explicit-project',
            );
          }
        }
      }
    });
  });

  group('calculateBaseUrl', () {
    test('defaults to https://storage.googleapis.com', () {
      expect(
        calculateBaseUrl(null, true, null),
        Uri.https('storage.googleapis.com'),
      );
      expect(
        calculateBaseUrl(null, false, null),
        Uri.https('storage.googleapis.com'),
      );
    });

    test('uses emulatorHost when apiEndpoint is null', () {
      expect(
        calculateBaseUrl(null, true, '127.0.0.1:9199'),
        Uri.http('127.0.0.1:9199'),
      );
      expect(
        calculateBaseUrl(null, true, 'http://127.0.0.1:9199'),
        Uri.http('127.0.0.1:9199'),
      );
      expect(
        calculateBaseUrl(null, true, 'https://localhost:4443'),
        Uri.https('localhost:4443'),
      );
    });

    test('apiEndpoint takes precedence over emulatorHost and picks scheme from '
        'useAuthWithCustomEndpoint', () {
      expect(
        calculateBaseUrl('127.0.0.1:9199', false, null),
        Uri.http('127.0.0.1:9199'),
      );
      expect(
        calculateBaseUrl('127.0.0.1:9199', false, 'localhost:4443'),
        Uri.http('127.0.0.1:9199'),
      );
      expect(
        calculateBaseUrl('storage.us-central1.rep.googleapis.com', true, null),
        Uri.https('storage.us-central1.rep.googleapis.com'),
      );
      expect(
        calculateBaseUrl(
          'storage.us-central1.rep.googleapis.com',
          true,
          '127.0.0.1:9199',
        ),
        Uri.https('storage.us-central1.rep.googleapis.com'),
      );
    });
  });
}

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

  group('calculateBaseUrl / calculateClient / calculateProjectId', () {
    final explicitClient = MockClient((_) async => http.Response('', 200));
    final defaultClient = MockClient((_) async => http.Response('', 200));
    final unauthClient = MockClient((_) async => http.Response('', 200));

    final cases = [
      (
        description: 'default (no endpoint, no emulator)',
        apiEndpoint: null,
        useAuthWithCustomEndpoint: true,
        emulatorHost: null,
        expectedUrl: Uri.https('storage.googleapis.com'),
        expectedClient: defaultClient,
        expectedProject: 'default-project',
      ),
      (
        description:
            'useAuthWithCustomEndpoint: false ignored without '
            'apiEndpoint',
        apiEndpoint: null,
        useAuthWithCustomEndpoint: false,
        emulatorHost: null,
        expectedUrl: Uri.https('storage.googleapis.com'),
        expectedClient: defaultClient,
        expectedProject: 'default-project',
      ),
      (
        description: 'emulator host (bare host:port)',
        apiEndpoint: null,
        useAuthWithCustomEndpoint: true,
        emulatorHost: '127.0.0.1:9199',
        expectedUrl: Uri.http('127.0.0.1:9199'),
        expectedClient: unauthClient,
        expectedProject: Storage.noProject,
      ),
      (
        description: 'emulator host with useAuthWithCustomEndpoint: false',
        apiEndpoint: null,
        useAuthWithCustomEndpoint: false,
        emulatorHost: '127.0.0.1:9199',
        expectedUrl: Uri.http('127.0.0.1:9199'),
        expectedClient: unauthClient,
        expectedProject: Storage.noProject,
      ),
      (
        description: 'emulator host with http:// scheme',
        apiEndpoint: null,
        useAuthWithCustomEndpoint: true,
        emulatorHost: 'http://127.0.0.1:9199',
        expectedUrl: Uri.http('127.0.0.1:9199'),
        expectedClient: unauthClient,
        expectedProject: Storage.noProject,
      ),
      (
        description: 'emulator host with https:// scheme',
        apiEndpoint: null,
        useAuthWithCustomEndpoint: true,
        emulatorHost: 'https://localhost:4443',
        expectedUrl: Uri.https('localhost:4443'),
        expectedClient: unauthClient,
        expectedProject: Storage.noProject,
      ),
      (
        description: 'custom apiEndpoint without auth (no emulator)',
        apiEndpoint: '127.0.0.1:9199',
        useAuthWithCustomEndpoint: false,
        emulatorHost: null,
        expectedUrl: Uri.http('127.0.0.1:9199'),
        expectedClient: unauthClient,
        expectedProject: Storage.noProject,
      ),
      (
        description: 'custom apiEndpoint without auth overrides emulator',
        apiEndpoint: '127.0.0.1:9199',
        useAuthWithCustomEndpoint: false,
        emulatorHost: 'localhost:4443',
        expectedUrl: Uri.http('127.0.0.1:9199'),
        expectedClient: unauthClient,
        expectedProject: Storage.noProject,
      ),
      (
        description: 'custom apiEndpoint with auth (no emulator)',
        apiEndpoint: 'storage.us-central1.rep.googleapis.com',
        useAuthWithCustomEndpoint: true,
        emulatorHost: null,
        expectedUrl: Uri.https('storage.us-central1.rep.googleapis.com'),
        expectedClient: defaultClient,
        expectedProject: 'default-project',
      ),
      (
        description: 'custom apiEndpoint with auth overrides emulator',
        apiEndpoint: 'storage.us-central1.rep.googleapis.com',
        useAuthWithCustomEndpoint: true,
        emulatorHost: '127.0.0.1:9199',
        expectedUrl: Uri.https('storage.us-central1.rep.googleapis.com'),
        expectedClient: defaultClient,
        expectedProject: 'default-project',
      ),
    ];

    for (final c in cases) {
      for (final (clientLabel, client) in [
        ('null', null),
        ('explicit', explicitClient),
      ]) {
        for (final projectId in [null, 'explicit-project', Storage.noProject]) {
          test(
            '${c.description} (client: $clientLabel, projectId: $projectId)',
            () async {
              final baseUrl = calculateBaseUrl(
                c.apiEndpoint,
                c.useAuthWithCustomEndpoint,
                c.emulatorHost,
              );
              final resolvedClient = await calculateClient(
                client,
                c.apiEndpoint,
                c.useAuthWithCustomEndpoint,
                c.emulatorHost,
                defaultClient: () => defaultClient,
                unauthenticatedClient: () => unauthClient,
              );
              final resolvedProject = await calculateProjectId(
                projectId,
                c.apiEndpoint,
                c.useAuthWithCustomEndpoint,
                c.emulatorHost,
                defaultProject: () => 'default-project',
              );

              expect(baseUrl, c.expectedUrl);
              expect(resolvedClient, same(client ?? c.expectedClient));
              expect(resolvedProject, projectId ?? c.expectedProject);

              // Default credentials must never be paired with cleartext HTTP.
              if (identical(resolvedClient, defaultClient)) {
                expect(baseUrl.scheme, 'https');
              }
            },
          );
        }
      }
    }
  });
}

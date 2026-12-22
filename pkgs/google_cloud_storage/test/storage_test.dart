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

import 'dart:io';

import 'package:google_cloud_rpc/retry.dart';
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

    test('does not look up the project ID when constructed', () async {
      var lookups = 0;
      storage = newStorage(
        client: MockClient((_) async => http.Response('{}', 200)),
        defaultProject: () {
          lookups++;
          return 'project';
        },
      );
      addTearDown(storage.close);
      expect(lookups, 0);

      await storage.listBuckets().drain<void>();
      await storage.listBuckets().drain<void>();
      expect(lookups, 1);
    });

    test('failed project ID lookup fails listBuckets', () async {
      storage = newStorage(
        client: MockClient((_) async => http.Response('{}', 200)),
        defaultProject: () async => throw const FormatException('no project'),
      );
      addTearDown(storage.close);

      await expectLater(
        storage.listBuckets(),
        emitsInOrder([emitsError(isFormatException), emitsDone]),
      );
    });

    test(
      'useAuthWithCustomEndpoint: false sends no Authorization header',
      testOn: 'vm',
      () async {
        // Only record whether the header is present so that a failure can't
        // print credentials.
        bool? hasAuthorization;
        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(server.close);
        server.listen((request) async {
          hasAuthorization =
              request.headers[HttpHeaders.authorizationHeader] != null;
          await request.response.close();
        });

        storage = Storage(
          projectId: 'test-project',
          apiEndpoint: '127.0.0.1:${server.port}',
          useAuthWithCustomEndpoint: false,
        );
        addTearDown(storage.close);

        await storage.bucketMetadata('bucket', retry: noRetry);
        expect(hasAuthorization, isFalse);
      },
    );
  });

  group('correct url/client/project', () {
    // A table-driven test that verifies that `calculateBaseUrl`,
    // `calculateClient`, and `calculateProjectId` return the correct values
    // for permutations of the arguments to the storage factory, plus the value
    // of the `STORAGE_EMULATOR_HOST` environment variable.
    //
    // The storage factory uses these functions to initialize `_baseUrl`,
    // `_httpClient`, and `_projectId`.
    final explicitClient = MockClient((_) async => http.Response('', 200));
    final defaultClient = MockClient((_) async => http.Response('', 200));
    final unauthClient = MockClient((_) async => http.Response('', 200));

    final cases = [
      (
        description: 'default (no endpoint, no emulator)',
        apiEndpoint: null,
        useAuthWithCustomEndpoint: true,
        storageEmulatorHost: null,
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
        storageEmulatorHost: null,
        expectedUrl: Uri.https('storage.googleapis.com'),
        expectedClient: defaultClient,
        expectedProject: 'default-project',
      ),
      (
        description: 'emulator host (bare host:port)',
        apiEndpoint: null,
        useAuthWithCustomEndpoint: true,
        storageEmulatorHost: '127.0.0.1:9199',
        expectedUrl: Uri.http('127.0.0.1:9199'),
        expectedClient: unauthClient,
        expectedProject: Storage.noProject,
      ),
      (
        description: 'emulator host with useAuthWithCustomEndpoint: false',
        apiEndpoint: null,
        useAuthWithCustomEndpoint: false,
        storageEmulatorHost: '127.0.0.1:9199',
        expectedUrl: Uri.http('127.0.0.1:9199'),
        expectedClient: unauthClient,
        expectedProject: Storage.noProject,
      ),
      (
        description: 'emulator host with http:// scheme',
        apiEndpoint: null,
        useAuthWithCustomEndpoint: true,
        storageEmulatorHost: 'http://127.0.0.1:9199',
        expectedUrl: Uri.http('127.0.0.1:9199'),
        expectedClient: unauthClient,
        expectedProject: Storage.noProject,
      ),
      (
        description: 'emulator host with https:// scheme',
        apiEndpoint: null,
        useAuthWithCustomEndpoint: true,
        storageEmulatorHost: 'https://localhost:4443',
        expectedUrl: Uri.https('localhost:4443'),
        expectedClient: unauthClient,
        expectedProject: Storage.noProject,
      ),
      (
        description: 'custom apiEndpoint without auth (no emulator)',
        apiEndpoint: '127.0.0.1:9199',
        useAuthWithCustomEndpoint: false,
        storageEmulatorHost: null,
        expectedUrl: Uri.http('127.0.0.1:9199'),
        expectedClient: unauthClient,
        expectedProject: 'default-project',
      ),
      (
        description: 'custom apiEndpoint without auth overrides emulator',
        apiEndpoint: '127.0.0.1:9199',
        useAuthWithCustomEndpoint: false,
        storageEmulatorHost: 'localhost:4443',
        expectedUrl: Uri.http('127.0.0.1:9199'),
        expectedClient: unauthClient,
        expectedProject: 'default-project',
      ),
      (
        description: 'custom apiEndpoint with auth (no emulator)',
        apiEndpoint: 'storage.us-central1.rep.googleapis.com',
        useAuthWithCustomEndpoint: true,
        storageEmulatorHost: null,
        expectedUrl: Uri.https('storage.us-central1.rep.googleapis.com'),
        expectedClient: defaultClient,
        expectedProject: 'default-project',
      ),
      (
        description: 'custom apiEndpoint with auth overrides emulator',
        apiEndpoint: 'storage.us-central1.rep.googleapis.com',
        useAuthWithCustomEndpoint: true,
        storageEmulatorHost: '127.0.0.1:9199',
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
                c.storageEmulatorHost,
              );
              final resolvedClient = await calculateClient(
                client,
                c.apiEndpoint,
                c.useAuthWithCustomEndpoint,
                c.storageEmulatorHost,
                defaultClient: () => defaultClient,
                unauthenticatedClient: () => unauthClient,
              );
              final resolvedProject = await calculateProjectId(
                projectId,
                c.apiEndpoint,
                c.storageEmulatorHost,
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

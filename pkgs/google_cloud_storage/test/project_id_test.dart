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

import 'package:test/test.dart';

void main() {
  test(
    'Storage looks up the default project ID only when a method needs it',
    timeout: const Timeout.factor(2),
    () async {
      final packageConfig = await Isolate.packageConfig;
      expect(packageConfig, isNotNull);

      // A metadata server that doesn't know the project ID, so that the
      // default project ID lookup fails.
      final metadataServer = await HttpServer.bind(
        InternetAddress.loopbackIPv4,
        0,
      );
      addTearDown(metadataServer.close);
      metadataServer.listen((request) async {
        request.response
          ..statusCode = HttpStatus.notFound
          ..write('not found');
        await request.response.close();
      });

      final scriptDir = await Directory.systemTemp.createTemp('storage_proj_');
      addTearDown(() => scriptDir.delete(recursive: true));
      final scriptFile = File('${scriptDir.path}/check_storage.dart');
      final dillFile = File('${scriptDir.path}/check_storage.dill');

      // An unhandled asynchronous error makes the script exit with a non-zero
      // exit code.
      await scriptFile.writeAsString('''
import 'package:google_cloud/google_cloud.dart';
import 'package:google_cloud_storage/google_cloud_storage.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

Future<void> main(List<String> args) async {
  final storage = Storage(
    client: MockClient((_) async => http.Response('not found', 404)),
  );
  switch (args.single) {
    case 'close':
      // Making no requests that need a project doesn't look one up.
      storage.close();
      print('ok:close');

    case 'list-buckets':
      // A request that needs a project gets the lookup error.
      try {
        await storage.listBuckets().drain<void>();
        throw StateError('Expected MetadataServerException');
      } on MetadataServerException {
        print('ok:list-buckets');
      } finally {
        storage.close();
      }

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

      Future<String> runCase(String mode) async {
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
            'GCE_METADATA_HOST': '127.0.0.1:${metadataServer.port}',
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

      expect(await runCase('close'), 'ok:close');
      expect(await runCase('list-buckets'), 'ok:list-buckets');
    },
  );
}

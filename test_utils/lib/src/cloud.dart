// Copyright 2025 Google LLC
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

import 'package:google_cloud_logging_v2/logging.dart';
import 'package:google_cloud_rpc/retry.dart';
import 'package:googleapis_auth/auth_io.dart' as auth;
import 'package:test/test.dart';

/// A real Google test account managed by bquinlan@google.com using Rhea.
const googleTestUser = 'daenerysstone.938939@gmail.com';

/// The id of the Google Cloud Project targeted by the test.
///
/// Taken from the `"GOOGLE_CLOUD_PROJECT"` environment variable.
///
/// Throws [StateError] if the environment variable is not set.
String get projectId =>
    Platform.environment['GOOGLE_CLOUD_PROJECT'] ??
    (throw StateError('Missing environment variable: GOOGLE_CLOUD_PROJECT'));

/// Whether the project is the test project used by Google Cloud Build.
bool get isTestProject => projectId == 'dart-sdk-testing';

/// The service used by the Google Cloud build test project.
const serviceAccount =
    'projects/dart-sdk-testing/serviceAccounts/'
    'integration-test-runner@dart-sdk-testing.iam.gserviceaccount.com';

/// Return log entries matching [filter].
///
/// Waits up to [timeout] for matching log entries to be available.
///
/// [filter] must be in [Logging query language][1]. For example,
/// `'textPayload:"Hello World"'`.
///
/// [1]: (https://docs.cloud.google.com/logging/docs/view/logging-query-language)
Future<List<LogEntry>> waitForLogs(
  String filter, {
  int count = 10,
  Duration timeout = const Duration(seconds: 60),
}) async {
  final client = await auth.clientViaApplicationDefaultCredentials(
    scopes: ['https://www.googleapis.com/auth/cloud-platform'],
  );
  final loggingService = LoggingServiceV2(client: client);
  try {
    final request = ListLogEntriesRequest(
      resourceNames: ['projects/$projectId'],
      filter: filter,
      orderBy: 'timestamp desc',
      pageSize: count,
    );

    final stopwatch = Stopwatch()..start();

    var first = true;
    var attempt = 1;
    do {
      if (!first) {
        await Future<void>.delayed(const Duration(seconds: 2));
      }
      first = false;
      final elapsed = stopwatch.elapsed;
      final maxRetryInterval = timeout - elapsed;
      if (maxRetryInterval <= Duration.zero) break;
      printOnFailure(
        '[waitForLogs] Waiting for logs matching "$filter"... '
        'elapsed: ${elapsed.inSeconds}s (attempt $attempt)',
      );
      final listResult = await loggingService.listLogEntries(
        request,
        // Cloud Logging allows 60 `entries.list` requests per minute per
        // project, so retry 429s for as long as `timeout` allows.
        retry: ExponentialRetry.onCodes(
          const [Code.resourceExhausted, Code.unavailable],
          maxDelay: const Duration(seconds: 5),
          maxRetryInterval: maxRetryInterval,
        ),
      );
      if (listResult.entries.isNotEmpty) {
        final finalElapsed = stopwatch.elapsed;
        printOnFailure(
          '[waitForLogs] Found ${listResult.entries.length} log entry(ies) '
          'for "$filter" in ${finalElapsed.inSeconds}s (attempt $attempt).',
        );
        return listResult.entries;
      }
      attempt++;
    } while (stopwatch.elapsed < timeout);
    throw StateError(
      'Log entries matching "$filter" were not found within the timeout.',
    );
  } finally {
    loggingService.close();
  }
}

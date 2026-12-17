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

import 'package:google_cloud_auth/src/no_redirect_client.dart';
import 'package:http/http.dart' as http;
import 'package:test/test.dart';

final class _FakeClient extends http.BaseClient {
  final http.StreamedResponse response;
  http.BaseRequest? lastRequest;
  bool closed = false;

  _FakeClient(this.response);

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    lastRequest = request;
    return response;
  }

  @override
  void close() {
    closed = true;
  }
}

void main() {
  test('send sets followRedirects to false', () async {
    final innerResponse = http.StreamedResponse(const Stream.empty(), 200);
    final inner = _FakeClient(innerResponse);
    final client = NoRedirectClient(inner);
    final request = http.Request('GET', Uri.https('example.com', '/path'))
      ..followRedirects = true;

    final response = await client.send(request);

    expect(inner.lastRequest, same(request));
    expect(inner.lastRequest!.followRedirects, isFalse);
    expect(response, same(innerResponse));
    expect(inner.closed, isFalse);
  });

  test('close closes the wrapped client', () {
    final inner = _FakeClient(http.StreamedResponse(const Stream.empty(), 200));

    NoRedirectClient(inner).close();

    expect(inner.closed, isTrue);
  });
}

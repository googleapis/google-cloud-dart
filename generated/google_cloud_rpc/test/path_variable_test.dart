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

import 'package:google_cloud_rpc/service_client.dart';
import 'package:test/test.dart';

void main() {
  group('encodePathVariable single segment', () {
    test('keeps unreserved characters', () {
      expect(
        encodePathVariable('a-b_c.d~e1', multiSegment: false),
        'a-b_c.d~e1',
      );
    });

    test('encodes "/"', () {
      expect(encodePathVariable('a/b', multiSegment: false), 'a%2Fb');
    });

    test('encodes "%"', () {
      expect(encodePathVariable('a%2Fb', multiSegment: false), 'a%252Fb');
      expect(encodePathVariable('%2E%2E', multiSegment: false), '%252E%252E');
      expect(encodePathVariable('%5f', multiSegment: false), '%255f');
    });

    test('encodes "+"', () {
      expect(
        encodePathVariable('+15551234567', multiSegment: false),
        '%2B15551234567',
      );
    });

    test('encodes "?", "#", space and non-ASCII characters', () {
      expect(
        encodePathVariable('a?b#c d', multiSegment: false),
        'a%3Fb%23c%20d',
      );
      expect(encodePathVariable('ä', multiSegment: false), '%C3%A4');
    });

    test('refuses empty, "." and ".."', () {
      expect(
        () => encodePathVariable('', multiSegment: false),
        throwsArgumentError,
      );
      expect(
        () => encodePathVariable('.', multiSegment: false),
        throwsArgumentError,
      );
      expect(
        () => encodePathVariable('..', multiSegment: false),
        throwsArgumentError,
      );
    });

    test('writes other values as string interpolation does', () {
      expect(encodePathVariable(42, multiSegment: false), '42');
      expect(encodePathVariable(1.5, multiSegment: false), '1.5');
      expect(encodePathVariable(true, multiSegment: false), 'true');
    });

    test('refuses null', () {
      expect(
        () => encodePathVariable(null, multiSegment: false),
        throwsArgumentError,
      );
    });

    test('accepts dots within a segment', () {
      expect(encodePathVariable('...', multiSegment: false), '...');
      expect(encodePathVariable('a..b', multiSegment: false), 'a..b');
    });
  });

  group('encodePathVariable multiple segments', () {
    test('keeps "/" between segments', () {
      expect(
        encodePathVariable('users/u1/notes/n1', multiSegment: true),
        'users/u1/notes/n1',
      );
    });

    test('encodes every segment', () {
      expect(
        encodePathVariable('users/u1/notes/a%2Fb', multiSegment: true),
        'users/u1/notes/a%252Fb',
      );
      expect(
        encodePathVariable('users/u1/notes/%2E%2E', multiSegment: true),
        'users/u1/notes/%252E%252E',
      );
      expect(
        encodePathVariable('users/u 1/notes/n?1', multiSegment: true),
        'users/u%201/notes/n%3F1',
      );
    });

    test('refuses null', () {
      expect(
        () => encodePathVariable(null, multiSegment: true),
        throwsArgumentError,
      );
    });

    test('refuses empty, "." and ".." segments', () {
      for (final value in [
        '',
        'users/u1/notes/',
        'users//notes',
        '/users/u1',
        'users/u1/notes/.',
        'users/u1/notes/..',
        'users/../notes',
      ]) {
        expect(
          () => encodePathVariable(value, multiSegment: true),
          throwsArgumentError,
          reason: value,
        );
      }
    });
  });

  group('request URL', () {
    // How generated methods build their URL.
    Uri url(String name) => Uri.https('example.googleapis.com')
        .replace(path: '/v1/${encodePathVariable(name, multiSegment: true)}');

    test('addresses the resource that was named', () {
      for (final id in [
        'n1',
        '+1555',
        'a%2Fb',
        '%2E%2E',
        '%5f',
        'a?b',
        'a#b',
        'a b',
      ]) {
        final name = 'users/u1/notes/$id';
        expect(url(name).pathSegments, [
          'v1',
          'users',
          'u1',
          'notes',
          id,
        ], reason: id);
      }
    });
  });
}

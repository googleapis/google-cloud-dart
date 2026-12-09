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

import 'package:google_cloud_protobuf/protobuf.dart';
import 'package:test/test.dart';

void main() {
  test('encode null', () {
    expect(WktValue(nullValue: WktNullValue.nullValue).toJson(), null);
  });

  test('decode null', () {
    expect(WktValue.fromJson(null).nullValue, WktNullValue.nullValue);
  });

  test('encode number', () {
    expect(WktValue(numberValue: 1.5).toJson(), 1.5);
  });

  test('decode number', () {
    expect(WktValue.fromJson(1.5).numberValue, 1.5);
  });

  test('decode int', () {
    expect(WktValue.fromJson(1).numberValue, 1.0);
  });

  test('encode string', () {
    expect(WktValue(stringValue: 'foo').toJson(), 'foo');
  });

  test('decode string', () {
    expect(WktValue.fromJson('foo').stringValue, 'foo');
  });

  test('encode bool', () {
    expect(WktValue(boolValue: true).toJson(), true);
  });

  test('decode bool', () {
    expect(WktValue.fromJson(true).boolValue, true);
  });

  test('encode list', () {
    expect(
      WktValue(
        listValue: WktListValue(
          values: [
            WktValue(stringValue: 'foo'),
            WktValue(nullValue: WktNullValue.nullValue),
          ],
        ),
      ).toJson(),
      ['foo', null],
    );
  });

  test('decode list', () {
    expect(
      WktValue.fromJson(['foo', null]).listValue?.values,
      containsAllInOrder([
        isA<WktValue>().having((e) => e.stringValue, 'stringValue', 'foo'),
        isA<WktValue>().having(
          (e) => e.nullValue,
          'nullValue',
          WktNullValue.nullValue,
        ),
      ]),
    );
  });

  test('encode struct', () {
    expect(
      WktValue(
        structValue: WktStruct(fields: {'foo': WktValue(stringValue: 'bar')}),
      ).toJson(),
      {'foo': 'bar'},
    );
  });

  test('decode struct', () {
    expect(
      WktValue.fromJson({'foo': 'bar', 'baz': null}).structValue?.fields,
      equals({
        'foo': isA<WktValue>().having(
          (e) => e.stringValue,
          'stringValue',
          'bar',
        ),
        'baz': isA<WktValue>().having(
          (e) => e.nullValue,
          'nullValue',
          WktNullValue.nullValue,
        ),
      }),
    );
  });

  test('decode invalid', () {
    expect(() => WktValue.fromJson(DateTime.now()), throwsFormatException);
  });
}

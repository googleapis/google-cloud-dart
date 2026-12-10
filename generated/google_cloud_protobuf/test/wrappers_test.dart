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

import 'dart:convert';
import 'dart:typed_data';

import 'package:google_cloud_protobuf/protobuf.dart';
import 'package:test/test.dart';

void main() {
  test('BoolValue', () {
    var expected = WktBoolValue(value: true);
    var actual = WktBoolValue.fromJson(
      encodeDecode(expected.toJson()) as Object,
    );
    expect(actual.value, expected.value);
  });

  test('FloatValue', () {
    var expected = WktFloatValue(value: 0.5);
    var actual = WktFloatValue.fromJson(
      encodeDecode(expected.toJson()) as Object,
    );
    expect(actual.value, expected.value);

    expect(WktFloatValue.fromJson(1).value, 1.0);
  });

  test('DoubleValue', () {
    var expected = WktDoubleValue(value: 0.5);
    var actual = WktDoubleValue.fromJson(
      encodeDecode(expected.toJson()) as Object,
    );
    expect(actual.value, expected.value);

    expect(WktDoubleValue.fromJson(1).value, 1.0);
  });

  group('NaN and Infinity', () {
    test('FloatValue', () {
      expect(WktFloatValue.fromJson('NaN').value, isNaN);
      expect(WktFloatValue.fromJson('Infinity').value, double.infinity);
      expect(
        WktFloatValue.fromJson('-Infinity').value,
        double.negativeInfinity,
      );

      // don't allow arbitrary strings for floats
      expect(() => WktFloatValue.fromJson('1.0').value, throwsFormatException);

      expect(WktFloatValue(value: double.nan).toJson(), 'NaN');
      expect(WktFloatValue(value: double.infinity).toJson(), 'Infinity');
      expect(
        WktFloatValue(value: double.negativeInfinity).toJson(),
        '-Infinity',
      );
    });

    test('DoubleValue', () {
      expect(WktDoubleValue.fromJson('NaN').value, isNaN);
      expect(WktDoubleValue.fromJson('Infinity').value, double.infinity);
      expect(
        WktDoubleValue.fromJson('-Infinity').value,
        double.negativeInfinity,
      );

      // don't allow arbitrary strings for doubles
      expect(() => WktDoubleValue.fromJson('1.0').value, throwsFormatException);

      expect(WktDoubleValue(value: double.nan).toJson(), 'NaN');
      expect(WktDoubleValue(value: double.infinity).toJson(), 'Infinity');
      expect(
        WktDoubleValue(value: double.negativeInfinity).toJson(),
        '-Infinity',
      );
    });
  });

  test('Int64Value', () {
    var expected = WktInt64Value(value: 5_000);
    expect(expected.toJson(), isA<String>());

    var actual = WktInt64Value.fromJson(
      encodeDecode(expected.toJson()) as Object,
    );
    expect(actual.value, expected.value);

    expect(WktInt64Value.fromJson('123').value, 123);
    expect(WktInt64Value.fromJson(123).value, 123);
  });

  test('Uint64Value', () {
    var expected = WktUint64Value(value: BigInt.from(5_000));
    expect(expected.toJson(), isA<String>());

    var actual = WktUint64Value.fromJson(
      encodeDecode(expected.toJson()) as Object,
    );
    expect(actual.value, expected.value);

    expect(WktUint64Value.fromJson('123').value, BigInt.from(123));
    expect(WktUint64Value.fromJson(123).value, BigInt.from(123));
  });

  test('Int32Value', () {
    var expected = WktInt32Value(value: 500);
    var actual = WktInt32Value.fromJson(
      encodeDecode(expected.toJson()) as Object,
    );
    expect(actual.value, expected.value);
  });

  test('StringValue', () {
    var expected = WktStringValue(value: 'foobar');
    var actual = WktStringValue.fromJson(
      encodeDecode(expected.toJson()) as Object,
    );
    expect(actual.value, expected.value);
  });

  test('BytesValue', () {
    var expected = WktBytesValue(value: Uint8List.fromList([1, 2, 3]));
    var actual = WktBytesValue.fromJson(
      encodeDecode(expected.toJson()) as Object,
    );
    var encoded = actual.value.map((item) => '$item').join(',');
    expect(encoded, '1,2,3');
  });

  test('Uint32Value', () {
    var expected = WktUint32Value(value: 500);
    var actual = WktUint32Value.fromJson(
      encodeDecode(expected.toJson()) as Object,
    );
    expect(actual.value, expected.value);
  });
}

/// Encode the given object to a JSON string, then return the results of JSON
/// decoding that string.
dynamic encodeDecode(Object json) => jsonDecode(jsonEncode(json));

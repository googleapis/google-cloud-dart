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

import 'package:google_cloud_protobuf/protobuf.dart';
import 'package:test/test.dart';

void main() {
  test('Struct', () {
    const data = '''{
  "indexes_entries_scanned": "1000",
  "documents_scanned": "20",
  "billing_details" : {
    "documents_billable": "20",
    "index_entries_billable": "1000",
    "min_query_cost": "0"
  }
}
''';

    final struct = WktStruct.fromJson(jsonDecode(data) as Object);
    expect(struct.fields, hasLength(3));
    expect(struct.fields['billing_details'], isA<WktValue>());
    final billingDetails = struct.fields['billing_details']!;
    expect(billingDetails.structValue, isNotNull);

    expect(struct.toJson(), {
      'indexes_entries_scanned': '1000',
      'documents_scanned': '20',
      'billing_details': {
        'documents_billable': '20',
        'index_entries_billable': '1000',
        'min_query_cost': '0',
      },
    });
  });

  test('ListValue', () {
    const data = '''[
  {"query_scope": "Collection", "properties": "(foo ASC, __name__ ASC)"},
  {"query_scope": "Collection", "properties": "(bar ASC, __name__ ASC)"}
]
''';

    final list = WktListValue.fromJson(jsonDecode(data) as Object);
    expect(list.values, hasLength(2));
    expect(list.values[0].structValue, isNotNull);
    expect(list.values[1].structValue, isNotNull);
    final childStruct = list.values[0].structValue!;
    expect(childStruct.fields, hasLength(2));

    expect(list.toJson(), [
      {'query_scope': 'Collection', 'properties': '(foo ASC, __name__ ASC)'},
      {'query_scope': 'Collection', 'properties': '(bar ASC, __name__ ASC)'},
    ]);
  });

  group('cyclic JSON', () {
    test('a map that contains itself', () {
      final map = <String, dynamic>{};
      map['self'] = map;
      expect(() => WktValue.fromJson(map), throwsFormatException);
      expect(() => WktStruct.fromJson(map), throwsFormatException);
    });

    test('a list that contains itself', () {
      final list = <dynamic>[];
      list.add(list);
      expect(() => WktValue.fromJson(list), throwsFormatException);
      expect(() => WktListValue.fromJson(list), throwsFormatException);
    });

    test('a cycle through a map and a list', () {
      final map = <String, dynamic>{};
      map['list'] = [map];
      expect(() => WktValue.fromJson(map), throwsFormatException);
    });

    test('a map used twice without a cycle', () {
      final shared = {'a': 1};
      final value = WktValue.fromJson({
        'x': shared,
        'y': [shared, shared],
      });
      expect(value.toJson(), {
        'x': {'a': 1.0},
        'y': [
          {'a': 1.0},
          {'a': 1.0},
        ],
      });
    });

    test('a later decode works after a cycle was rejected', () {
      final map = <String, dynamic>{};
      map['self'] = map;
      expect(() => WktValue.fromJson(map), throwsFormatException);
      map['self'] = 'no longer a cycle';
      expect(WktValue.fromJson(map).toJson(), {'self': 'no longer a cycle'});
    });
  });

  test('NullValue', () {
    expect(WktValue.fromJson(null).nullValue, isNotNull);
    expect(WktValue.fromJson('foo').nullValue, isNull);

    expect(WktValue(nullValue: WktNullValue.nullValue).toJson(), isNull);
  });

  group('Value', () {
    test('numberValue', () {
      expect(WktValue.fromJson(3).numberValue, 3);
      expect(WktValue.fromJson(3.14).numberValue, 3.14);

      expect(WktValue(numberValue: 3).toJson(), 3);
      expect(WktValue(numberValue: 3.14).toJson(), 3.14);
    });

    test('stringValue', () {
      expect(WktValue.fromJson('foo bar').stringValue, 'foo bar');
      expect(WktValue(stringValue: 'foo bar').toJson(), 'foo bar');
    });

    test('boolValue', () {
      expect(WktValue.fromJson(true).boolValue, true);
      expect(WktValue(boolValue: true).toJson(), true);
    });

    test('structValue', () {
      const data = '{"foo": "one", "bar": 3.14, "baz": null}';

      final struct = WktValue.fromJson(jsonDecode(data)).structValue;
      expect(struct, isNotNull);
      expect(struct!.fields, hasLength(3));

      final actual = struct.toJson();
      expect(actual, {'foo': 'one', 'bar': 3.14, 'baz': null});
    });

    test('listValue', () {
      const data = '["foo", 3, false, true, 3.14, null]';

      final list = WktValue.fromJson(jsonDecode(data)).listValue;
      expect(list, isNotNull);
      expect(list!.values, hasLength(6));

      final actual = list.toJson();
      expect(actual, ['foo', 3.0, false, true, 3.14, null]);
    });
  });
}

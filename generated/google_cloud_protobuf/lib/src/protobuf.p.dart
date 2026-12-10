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

// ignore_for_file: avoid_classes_with_only_static_members

part of 'api.g.dart';

/// An abstract class that can return a JSON representation of itself.
///
/// Classes that implement [JsonEncodable] will often have a `fromJson()`
/// constructor.
abstract class JsonEncodable {
  Object? toJson();
}

/// The abstract common superclass of all messages.
abstract class ProtoMessage implements JsonEncodable {
  /// The fully qualified name of this message, i.e., `google.protobuf.Duration`
  /// or `google.rpc.ErrorInfo`.
  final String qualifiedName;

  ProtoMessage(this.qualifiedName);
}

/// The abstract common superclass of all enum values.
abstract class ProtoEnum implements JsonEncodable {
  final String value;

  const ProtoEnum(this.value);

  @override
  Object? toJson() => value;

  @override
  bool operator ==(Object other) =>
      other is ProtoEnum &&
      other.runtimeType == runtimeType &&
      value == other.value;

  @override
  int get hashCode => value.hashCode;
}

/// `Any` contains an arbitrary serialized message along with a URL that
/// describes the type of the serialized message.
class WktAny extends ProtoMessage {
  static const String fullyQualifiedName = 'google.protobuf.Any';

  // This list needs to be kept in sync with generator/internal/dart/dart.go.
  static const Set<String> _customEncodedTypes = {
    'google.protobuf.BoolValue',
    'google.protobuf.BytesValue',
    'google.protobuf.DoubleValue',
    'google.protobuf.Duration',
    'google.protobuf.FieldMask',
    'google.protobuf.FloatValue',
    'google.protobuf.Int32Value',
    'google.protobuf.Int64Value',
    'google.protobuf.ListValue',
    'google.protobuf.StringValue',
    'google.protobuf.Struct',
    'google.protobuf.Timestamp',
    'google.protobuf.UInt32Value',
    'google.protobuf.UInt64Value',
    'google.protobuf.Value',
  };

  /// The raw JSON encoding of the underlying value.
  final Map<String, dynamic> json;

  WktAny({required this.json}) : super(fullyQualifiedName);

  /// Create a [WktAny] from an existing [message].
  WktAny.from(ProtoMessage message) : json = {}, super(fullyQualifiedName) {
    packInto(message);
  }

  factory WktAny.fromJson(Object? json) =>
      WktAny(json: json as Map<String, dynamic>);

  /// '@type' will be something like
  /// `type.googleapis.com/google.protobuf.Duration`, or
  /// `type.googleapis.com/google.rpc.ErrorInfo`.
  String get _type => json['@type'] as String;

  /// Return the fully qualified name of the contained type.
  ///
  /// For example, `google.protobuf.Duration`, or `google.rpc.ErrorInfo`.
  String get typeName {
    const prefix = 'type.googleapis.com/';

    final type = _type;

    // Only extract the type name if we recognize the prefix.
    if (type.startsWith(prefix)) {
      return type.substring(prefix.length);
    } else {
      return type;
    }
  }

  /// Returns whether the type represented by this `Any` is the same as [name].
  ///
  /// [name] should be a fully qualified type name, for example,
  /// `google.protobuf.Duration` or `google.rpc.ErrorInfo`.
  bool isType(String name) => typeName == name;

  /// Deserialize a message from this `Any` object.
  ///
  /// For most message types, you should pass the `<type>.fromJson` constructor
  /// into this method. Eg.:
  ///
  /// ```dart
  /// if (any.isType(Status.fullyQualifiedName)) {
  ///   final status = any.unpackFrom(Status.fromJson);
  ///   ...
  /// }
  /// ```
  T unpackFrom<T extends ProtoMessage, S>(T Function(S) decoder) {
    final name = typeName;

    if (_customEncodedTypes.contains(name)) {
      // Handle custom types:
      //   { "@type": "type.googl...obuf.Duration", "value": "1.212s" }
      return decoder(json['value'] as S);
    } else {
      return decoder(json as S);
    }
  }

  /// Serialize the given message into this `Any` instance.
  void packInto(ProtoMessage message) {
    final qualifiedName = message.qualifiedName;

    // @type
    json['@type'] = 'type.googleapis.com/$qualifiedName';

    // values
    final encoded = message.toJson();
    if (_customEncodedTypes.contains(qualifiedName)) {
      json['value'] = encoded;
    } else {
      for (final key in (encoded as Map).cast<String, dynamic>().keys) {
        json[key] = encoded[key];
      }
    }
  }

  @override
  Map<String, dynamic> toJson() => json;

  @override
  String toString() => 'Any($typeName)';
}

/// `Value` represents a dynamically typed value which can be either
/// null, a number, a string, a boolean, a recursive struct value, or a
/// list of values. A producer of value is expected to set one of these
/// variants. Absence of any variant indicates an error.
///
/// The JSON representation for `Value` is JSON value.
class WktValue extends ProtoMessage {
  static const String fullyQualifiedName = 'google.protobuf.Value';

  /// Represents a null value.
  final WktNullValue? nullValue;

  /// Represents a double value.
  final double? numberValue;

  /// Represents a string value.
  final String? stringValue;

  /// Represents a boolean value.
  final bool? boolValue;

  /// Represents a structured value.
  final WktStruct? structValue;

  /// Represents a repeated `Value`.
  final WktListValue? listValue;

  WktValue({
    this.nullValue,
    this.numberValue,
    this.stringValue,
    this.boolValue,
    this.structValue,
    this.listValue,
  }) : super(fullyQualifiedName);

  factory WktValue.fromJson(Object? json) => _fromJson(json);

  /// Decodes [json], where [seen] holds the maps and lists that contain it and
  /// are being decoded.
  static WktValue _fromJson(Object? json, [Set<Object>? seen]) {
    switch (json) {
      case null:
        return WktValue(nullValue: WktNullValue.nullValue);
      case double d:
        return WktValue(numberValue: d);
      case int i:
        return WktValue(numberValue: i.toDouble());
      case String s:
        return WktValue(stringValue: s);
      case bool b:
        return WktValue(boolValue: b);
      case List<dynamic> l:
        return WktValue(listValue: _WktListValueHelper.decode(l, seen));
      case Map<dynamic, dynamic> m:
        return WktValue(structValue: _WktStructHelper.decode(m, seen));
      default:
        throw FormatException('Invalid Value: $json');
    }
  }

  @override
  Object? toJson() =>
      numberValue ??
      stringValue ??
      boolValue ??
      listValue?.toJson() ??
      structValue?.toJson();

  @override
  String toString() {
    final contents = [
      if (nullValue != null) 'nullValue=$nullValue',
      if (numberValue != null) 'numberValue=$numberValue',
      if (stringValue != null) 'stringValue=$stringValue',
      if (boolValue != null) 'boolValue=$boolValue',
    ].join(',');
    return 'Value($contents)';
  }
}

/// Called from the [WktDuration] constructor to validate the construction
/// parameters.
extension DurationExtension on WktDuration {
  void _validate() {
    // For durations of one second or more, a non-zero value for the `nanos`
    // field must be of the same sign as the `seconds` field.
    if ((seconds < 0 && nanos > 0) || (seconds > 0 && nanos < 0)) {
      throw ArgumentError('seconds and nanos must have the same sign');
    }

    // Nanos must be from -999,999,999 to +999,999,999 inclusive.
    if (nanos < -999_999_999 || nanos > 999_999_999) {
      throw ArgumentError('nanos out of range');
    }
  }
}

class _WktDurationHelper {
  /// Encode into a decimal representation of the seconds and nanos, suffixed
  /// with 's'.
  ///
  /// E.g., 3 seconds with 0 nanoseconds would be '3s'; 3 seconds with 70
  /// nanosecond would be '3.000000070s'.
  /// See
  /// [Duration.java](https://github.com/protocolbuffers/protobuf/blob/44025909eb7064a008decaa60c305bddc8757b3a/java/util/src/main/java/com/google/protobuf/util/Durations.java#L200)
  static String encode(WktDuration duration) {
    var seconds = duration.seconds;
    var nanos = duration.nanos;

    final result = StringBuffer();
    if (seconds < 0 || nanos < 0) {
      result.write('-');
      seconds = -seconds;
      nanos = -nanos;
    }
    result.write(seconds);
    if (nanos != 0) {
      result
        ..write('.')
        ..write(_formatNanos(nanos));
    }
    result.write('s');
    return result.toString();
  }

  static String _formatNanos(int nanos) {
    if (nanos % 1_000_000 == 0) {
      return (nanos ~/ 1_000_000).toString().padLeft(3, '0');
    } else if (nanos % 1_000 == 0) {
      return (nanos ~/ 1_000).toString().padLeft(6, '0');
    } else {
      return nanos.toString().padLeft(9, '0');
    }
  }

  /// Decode a string representation of the duration.
  ///
  /// This is a decimal value suffixed with 's'. 3 seconds with 0 nanoseconds
  /// would be '3s'; 3 seconds with 70 nanosecond would be '3.00000007s'.
  static WktDuration decode(Object? format) {
    if (!(format as String).endsWith('s')) {
      throw const FormatException("duration value should end in 's'");
    }

    // '-123.456s'
    format = format.substring(0, format.length - 1);
    final negative = format.startsWith('-');

    final parts = format.split('.');
    if (parts.length > 2) {
      throw const FormatException('too many periods');
    }

    final seconds = int.parse(parts[0]);
    if (parts.length == 1) {
      return WktDuration(seconds: seconds, nanos: 0);
    }

    final nanos = int.parse(parts[1].padRight(9, '0'));
    return WktDuration(seconds: seconds, nanos: negative ? -nanos : nanos);
  }
}

class _WktFieldMaskHelper {
  /// Encode the field mask as a single comma-separated string.
  ///
  /// See https://protobuf.dev/reference/php/api-docs/Google/Protobuf/FieldMask.html
  /// See https://github.com/protocolbuffers/protobuf/blob/d4ea3dd49c093435443c129497a3e1f0d5b8cd3e/java/util/src/main/java/com/google/protobuf/util/FieldMaskUtil.java#L137
  static String encode(WktFieldMask fieldMask) => fieldMask.paths
      .where((path) => path.isNotEmpty)
      .map(_lowerUnderscoreToLowerCamel)
      .join(',');

  /// Decode the field mask from a single comma-separated string.
  static WktFieldMask decode(Object? format) {
    if (format is! String) {
      throw FormatException(
        'Expected string for FieldMask, got ${format.runtimeType}',
      );
    }
    final paths = <String>[
      for (final path in format.split(','))
        if (path.isNotEmpty) _lowerCamelToLowerUnderscore(path),
    ];
    return WktFieldMask(paths: paths);
  }

  static String _lowerUnderscoreToLowerCamel(String str) {
    final sb = StringBuffer();
    var capitalizeNext = false;
    for (var i = 0; i < str.length; i++) {
      final c = str[i];
      if (c == '_') {
        capitalizeNext = true;
      } else if (capitalizeNext) {
        sb.write(c.toUpperCase());
        capitalizeNext = false;
      } else {
        sb.write(c.toLowerCase());
      }
    }
    return sb.toString();
  }

  static String _lowerCamelToLowerUnderscore(String str) {
    final sb = StringBuffer();
    for (var i = 0; i < str.length; i++) {
      final c = str[i];
      final codeUnits = c.codeUnits;
      // A-Z code units in [65, 90].
      if (codeUnits.length == 1 && codeUnits[0] >= 65 && codeUnits[0] <= 90) {
        sb.write('_');
      }
      sb.write(c.toLowerCase());
    }
    return sb.toString();
  }
}

/// Called from the [WktTimestamp] constructor to validate construction
/// parameters.
extension TimestampExtension on WktTimestamp {
  /// The minimum value for [seconds]; corresponds to `'0001-01-01T00:00:00Z'`.
  static const int minSeconds = -62135596800;

  /// The maximum value for [seconds]; corresponds to `'9999-12-31T23:59:59Z'`.
  static const int maxSeconds = 253402300799;

  /// This timestamp as a [DateTime].
  ///
  /// The [DateTime] will be in UTC and the nanoseconds precision of the
  /// [WktTimestamp] will be reduced to microsecond precision.
  DateTime toDateTime() => DateTime.fromMicrosecondsSinceEpoch(
    seconds * 1_000_000 + (nanos / 1000).round(),
    isUtc: true,
  );

  void _validate() {
    if (seconds < minSeconds || seconds > maxSeconds) {
      throw ArgumentError('seconds out of range');
    }
    if (nanos < 0 || nanos >= 1_000_000_000) {
      throw ArgumentError('nanos out of range');
    }
  }
}

extension DateTimeToTimestampExtension on DateTime {
  /// This UTC `DateTime` as a [WktTimestamp].
  WktTimestamp toTimestamp() {
    if (!isUtc) {
      throw StateError('DateTime must be in UTC');
    }
    return WktTimestamp(
      seconds: microsecondsSinceEpoch ~/ 1_000_000,
      nanos: microsecondsSinceEpoch % 1_000_000 * 1000,
    );
  }
}

class _WktTimestampHelper {
  static final RegExp _rfc3339 = RegExp(
    //
    r'^(\d{4})-' // year
    r'(\d{2})-' // month
    r'(\d{2})T' // day
    r'(\d{2}):' // hour
    r'(\d{2}):' // minute
    r'(\d{2})' // second
    r'(\.\d+)?' // fractional seconds
    r'Z?', // timezone
  );

  /// Encode the timestamp in RFC3339/UTC format.
  static String encode(WktTimestamp timestamp) {
    final nanos = timestamp.nanos;

    // 0:0 is 1970-01-01T00:00:00Z.
    final dateTime = DateTime.utc(1970, 1, 1, 0, 0, timestamp.seconds, 0, 0);

    String two(int value) => value.toString().padLeft(2, '0');

    final year = dateTime.year.toString().padLeft(4, '0');
    final month = two(dateTime.month);
    final day = two(dateTime.day);
    final hour = two(dateTime.hour);
    final minute = two(dateTime.minute);
    final second = two(dateTime.second);

    String nanosStr;
    if (nanos == 0) {
      nanosStr = '';
    } else {
      nanosStr = '.${nanos.toString().padLeft(9, '0')}';

      while (nanosStr.endsWith('000')) {
        nanosStr = nanosStr.substring(0, nanosStr.length - 3);
      }
    }

    // construct "2017-01-15T01:30:15.01Z"
    return '$year-$month-${day}T$hour:$minute:$second${nanosStr}Z';
  }

  /// Decode the timestamp from a RFC3339/UTC format string.
  static WktTimestamp decode(Object? value) {
    // DateTime will throw a FormatException on parse issues.
    final dateTime = DateTime.parse(value as String);
    final seconds = dateTime.millisecondsSinceEpoch ~/ 1_000;

    // Parse nanos separately as DateTime only has microseconds resolution.
    var nanos = 0;
    final match = _rfc3339.firstMatch(value)!;
    final fractionalSeconds = match.group(7);
    if (fractionalSeconds != null) {
      nanos = int.parse(fractionalSeconds.substring(1).padRight(9, '0'));
    }

    // If seconds is negative adjust for a positive nanos value.
    return WktTimestamp(
      seconds: seconds < 0 && nanos > 0 ? seconds - 1 : seconds,
      nanos: nanos,
    );
  }
}

class _WktDoubleValueHelper {
  static Object encode(WktDoubleValue value) => encodeDouble(value.value)!;

  static WktDoubleValue decode(Object? value) =>
      WktDoubleValue(value: decodeDouble(value));
}

class _WktFloatValueHelper {
  static Object encode(WktFloatValue value) => encodeDouble(value.value)!;

  static WktFloatValue decode(Object? value) =>
      WktFloatValue(value: decodeDouble(value));
}

class _WktInt64ValueHelper {
  static String encode(WktInt64Value value) => value.value.toString();

  static WktInt64Value decode(Object? value) =>
      WktInt64Value(value: decodeInt64(value));
}

class _WktUint64ValueHelper {
  static String encode(WktUint64Value value) => value.value.toString();

  static WktUint64Value decode(Object? value) =>
      WktUint64Value(value: decodeUint64(value));
}

class _WktInt32ValueHelper {
  static int encode(WktInt32Value value) => value.value;

  static WktInt32Value decode(Object? value) =>
      WktInt32Value(value: value as int);
}

class _WktUint32ValueHelper {
  static int encode(WktUint32Value value) => value.value;

  static WktUint32Value decode(Object? value) =>
      WktUint32Value(value: value as int);
}

class _WktBoolValueHelper {
  static bool encode(WktBoolValue value) => value.value;

  static WktBoolValue decode(Object? value) =>
      WktBoolValue(value: value as bool);
}

class _WktStringValueHelper {
  static String encode(WktStringValue value) => value.value;

  static WktStringValue decode(Object? value) =>
      WktStringValue(value: value as String);
}

class _WktBytesValueHelper {
  static String encode(WktBytesValue value) => encodeBytes(value.value)!;

  static WktBytesValue decode(Object? value) =>
      WktBytesValue(value: decodeBytes(value as String));
}

/// Adds [container], a map or list that is about to be decoded, to [seen], the
/// maps and lists that contain it and are being decoded.
///
/// Returns [seen], or a new set if [seen] is null. Throws a [FormatException]
/// if [container] is already in [seen]: it then contains itself, which JSON
/// cannot represent, so decoding it would never end.
Set<Object> _addContainer(Object container, Set<Object>? seen) {
  final containers = seen ?? Set<Object>.identity();
  if (!containers.add(container)) {
    throw const FormatException('Invalid Value: the JSON contains a cycle');
  }
  return containers;
}

class _WktStructHelper {
  static Map<String, Object?> encode(WktStruct value) =>
      value.fields.map((key, value) => MapEntry(key, value.toJson()));

  static WktStruct decode(Object? value, [Set<Object>? seen]) {
    final map = value as Map<String, dynamic>;
    final containers = _addContainer(map, seen);
    final fields = map.map(
      (key, value) => MapEntry(key, WktValue._fromJson(value, containers)),
    );
    // A map that is used more than once without a cycle still decodes.
    containers.remove(map);
    return WktStruct(fields: fields);
  }
}

class _WktListValueHelper {
  static List<Object?> encode(WktListValue value) =>
      value.values.map((v) => v.toJson()).toList();

  static WktListValue decode(Object? value, [Set<Object>? seen]) {
    final list = value as List;
    final containers = _addContainer(list, seen);
    final values = list.map((v) => WktValue._fromJson(v, containers)).toList();
    // A list that is used more than once without a cycle still decodes.
    containers.remove(list);
    return WktListValue(values: values);
  }
}

/// See https://protobuf.dev/programming-guides/json/#null-values
class _WktNullValueHelper {
  static Object? encode(WktNullValue value) => null;

  static WktNullValue decode(Object? value) {
    if (value == 'NULL_VALUE' || value == null) {
      return WktNullValue.nullValue;
    }
    throw FormatException('Invalid NullValue: $value');
  }
}

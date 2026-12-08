## 0.7.1-wip

- Fixed `StructuredLogger` and `createStructuredLog` throwing
  `Bad state: No element` for a stack trace with no frames, such as
  `StackTrace.empty`. The `stack_trace` and source location are omitted
  instead.

## 0.7.0

- **BREAKING:** Re-exported `LogEntry` (from `package:google_cloud_logging_v2`)
  now uses `Wkt`-prefixed protobuf types (`WktAny`, `WktStruct`,
  `WktTimestamp`).
- Require Dart 3.13.3.
- Require `google_cloud_logging_type: ^0.6.0` and
  `google_cloud_logging_v2: ^0.6.0`.

## 0.6.0+2

- Widened the `meta` constraint from `^1.18.2` to `^1.17.0`.

## 0.6.0+1

- Removed unexported `createStructuredLog` from library doc comment.
- Fixed grammatical error and broken `ARCHITECTURE.md` link in `interop.dart` doc comments.
- Fixed doc comment typo in `traceparent.dart`.

## 0.6.0

- Replaced `CloudLogger` with `StructuredLogger` which writes directly to
  stdout.
- Added `StructuredLogger.handleLogRecord` to integrate with `package:logging`.
- Added trace correlation support, parsing W3C `traceparent` headers and
  resolving trace and project context from the current `Zone`.
- Updated JSON sanitization to gracefully format cyclic references as
  `"[CIRCULAR]"` instead of throwing a `FormatException`.
- **BREAKING:** Removed the `CloudLogger` class and its `CloudLogger.printLogger` constructor.
- **BREAKING:** Removed `createStructuredLogFromEntry`.
- **BREAKING:** Removed public `formatStackTrace` function.

## 0.5.0

- Added `CloudLogger`
- Added `createStructuredLog`.
- Added `createStructuredLogFromEntry`.
- Added export `LogSeverity` from `google_cloud_logging_type`.
- Added export `LogEntry` from `google_cloud_logging_v2`.

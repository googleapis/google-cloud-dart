## 0.6.2-wip

- Omit `inner_stack_trace` from the error log when the inner stack trace has
  no frames, such as `StackTrace.empty`.

## 0.6.1

- Require Dart 3.13.3.
- Support `google_cloud_logging: '>=0.6.0 <0.8.0'`.

## 0.6.0+2

- Widened the `meta` constraint from `^1.18.2` to `^1.17.0`.

## 0.6.0+1

- Updated `README.md` to reference `StructuredLogger` instead of
  `currentLogger` and specify W3C `traceparent` headers.
- Expanded doc comments on `createLoggingMiddleware` and
  `cloudLoggingMiddleware` to explain `Zone` variable injection and
  `StructuredLogger` correlation.

## 0.6.0

- Added the trace context to each request's `Zone` so that
  `package:google_cloud_logging` can correlate logs with
  the incoming request.
- **BREAKING:** Removed `TraceContextData`.
- **BREAKING:** Removed `currentLogger`.

## 0.5.0

- Initial release.

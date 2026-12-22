## Testing instructions

- Tests that depend on the passage of time use `package:fake_async`, so they
  are fast and deterministic (see `fakeAsyncTest` in
  `test/service_client_lifecycle_test.dart`). Code under test must read the
  time from `package:clock` (`clock.now()`, `clock.stopwatch()`) rather than
  `DateTime.now()` or `Stopwatch`, which fake time doesn't control.
  `const Clock()` always reads the system time too, so don't use it as the
  default value of a `Clock` parameter; instead make the parameter nullable
  (`Clock? clock`) and default to the zone's `clock` in the body (see
  `delaySequence` in `lib/src/retry.dart`).
- In a `fakeAsyncTest`, `neverCalled` creates timers that only fire when the
  test elapses time. Until then they are in `async.pendingTimers`, and a test
  that never elapses time waits for them until it times out.

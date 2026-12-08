# `ServiceClient` State Machine (`_Call`)

This document describes the state machine implemented by
[`_Call`](lib/service_client.dart#L406-L700) in
[`lib/service_client.dart`](lib/service_client.dart). Both unary calls
([`_makeRequest`](lib/service_client.dart#L303-L319), which subscribes
immediately via `.messages.single`) and streaming calls
([`_makeStreamingRequest`](lib/service_client.dart#L325-L346), which returns
`.messages` for the caller to listen to) run on this same machine.

Every external callback — listener lifecycle hooks, `http.Client.send`
settlements, response stream events, and timers — is handled by a synchronous
method with no `await`, so `_Call`'s state cannot change mid-transition
([L402–L405](lib/service_client.dart#L402-L405)).

## Lifecycle Diagram

![ServiceClient Call Lifecycle (_Call) Statechart](state_machine.svg)

In-state events (`onData`, `onPause`, `onResume`, and stale callbacks from
abandoned attempts) do not change the lifecycle state. They are summarized in
the three orthogonal bottom dock cards (`Pause and Resume`, `Timers and Timeout
Messages`, and `Abandoned Attempts and Cleanup`) and detailed in the tables
below.

## States, Field Predicates, and Test Groups

Pause state (`_controller.isPaused`) is orthogonal to the six leaf lifecycle
states: pausing stops `_stallTimer` and pauses `_subscription` (after one
microtask), while `_deadlineTimer` and `_retryTimer` continue running.
[`_hasResponse`](lib/service_client.dart#L467) is a purely computed getter
(`_subscription != null`), used only in timer callbacks to select the
`TimeoutException` message.

Each state and orthogonal dock card maps 1-to-1 to a top-level `group(...)` in
[`service_client_lifecycle_test.dart`](test/service_client_lifecycle_test.dart):

| State / Dock Card | Composite Scope | `_currentAttempt` | `_canRetry` | `_subscription` | Active timers | Entered by | Test group (`test/service_client_lifecycle_test.dart`) |
|---|---|---|---|---|---|---|---|
| *(pre-`_Call`)* | — | — | — | — | — | [`ServiceClient`](lib/service_client.dart#L162-L274) methods | [`Parameter Validation and Method Wiring`](test/service_client_lifecycle_test.dart#L74) |
| **Waiting for Listen** | top-level | `null` | `true` | `null` | none | [`_Call`](lib/service_client.dart#L441-L459) constructor | [`Waiting for Listen`](test/service_client_lifecycle_test.dart#L284) |
| **Awaiting Headers** | **Active Attempt** › **Retryable** | token | `true` | `null` | `_deadlineTimer`¹, `_stallTimer`² | [`_startAttempt`](lib/service_client.dart#L469-L515) | [`Awaiting Headers`](test/service_client_lifecycle_test.dart#L337) |
| **Buffering Body** | **Active Attempt** › **Retryable** | token | `true` | non-empty bytes | `_deadlineTimer`¹, `_stallTimer`² | [`_onResponse`](lib/service_client.dart#L517-L547) → [`_readBody`](lib/service_client.dart#L569-L580) | [`Buffering Body`](test/service_client_lifecycle_test.dart#L783) |
| **Streaming SSE** | **Active Attempt** *(no retry)* | token | `false` | decoded SSE maps | `_deadlineTimer`¹, `_stallTimer`² | [`_onResponse`](lib/service_client.dart#L548-L557) → [`_listen`](lib/service_client.dart#L586-L607) | [`Streaming SSE`](test/service_client_lifecycle_test.dart#L1297) |
| **Retry Backoff** | top-level | `null` | `true` | `null` | `_retryTimer` | [`_fail`](lib/service_client.dart#L656) | [`Retry Backoff`](test/service_client_lifecycle_test.dart#L1898) |
| **Done** *(Succeeded / Failed / Cancelled)* | top-level (terminal) | `null` | last value | `null` | none | [`_succeed`](lib/service_client.dart#L641-L644), [`_fail`](lib/service_client.dart#L663-L664), [`_cancel`](lib/service_client.dart#L630-L638) | [`Done`](test/service_client_lifecycle_test.dart#L2209) |
| **Abandoned Attempts and Cleanup** *(dock)* | orthogonal (all states) | `!identical` guard | — | — | — | [`_startAttempt`](lib/service_client.dart#L490-L512), [`_endAttempt`](lib/service_client.dart#L672-L678), [`_cancel`](lib/service_client.dart#L630-L638) | [`Abandoned Attempts and Cleanup`](test/service_client_lifecycle_test.dart#L2250) |
| **Pause and Resume** *(dock)* | orthogonal (`_controller.isPaused`) | any | — | paused via microtask / `_listen` | `_stallTimer` stopped; `_deadlineTimer` & `_retryTimer` run | [`_pause`](lib/service_client.dart#L609-L623), [`_resume`](lib/service_client.dart#L625-L628), [`_listen`](lib/service_client.dart#L606) | [`Pause and Resume`](test/service_client_lifecycle_test.dart#L2533) |
| **Timers and Timeout Messages** *(dock)* | **Active Attempt** & **Retry Backoff** | — | — | — | `_deadlineTimer`¹, `_stallTimer`², `_retryTimer` | [`_startAttempt`](lib/service_client.dart#L472-L483), [`_restartStallTimer`](lib/service_client.dart#L682-L699), [`_fail`](lib/service_client.dart#L656) | *(tested across state groups)* |

- ¹ Active when `_timeout != null`; resets per attempt and **counts paused
  time**.
- ² Active when `_stallTimeout != null` and `!_controller.isPaused` (always
  `null` for unary calls); **does not count paused time**.

## Event × State Transition Matrix

Conventions:

- `—` means the event cannot occur in that state for the current attempt.
- **→ Retry Backoff / Done** means [`_fail`](lib/service_client.dart#L649-L665)
  runs [`_endAttempt`](lib/service_client.dart#L672-L678), then evaluates
  `_canRetry && error is Exception && _retry.isRetryable(error) &&
  _delays.moveNext()` inside `try`/`catch`
  ([L651–L662](lib/service_client.dart#L651-L662)): if all hold, it enters
  **Retry Backoff** (`_retryTimer = Timer(_delays.current, _startAttempt)`);
  otherwise — or if the retry check throws, replacing `(error, stackTrace)`
  with the thrown error — it calls `_controller.addError` and
  `unawaited(_controller.close())` (**Done**, Failed).

| Event | Waiting for Listen | Awaiting Headers | Buffering Body | Streaming SSE | Retry Backoff | Done |
|---|---|---|---|---|---|---|
| `onListen` | **→ Awaiting Headers** [`onListen`](lib/service_client.dart#L451-L458) → [`_startAttempt`](lib/service_client.dart#L469-L515): binds pause/resume/cancel, inits `_delays`, mints `_currentAttempt`, starts timers, calls `_send`. | — | — | — | — | — |
| `_send` → non-2xx response (current) | — | **→ Buffering Body** [`_onResponse`](lib/service_client.dart#L517) ([L519–L528](lib/service_client.dart#L519-L528)): restarts stall timer, calls [`_readBody`](lib/service_client.dart#L569-L580) (pauses sub if paused). | — | — | — | — |
| `_send` → 2xx unary or streaming `application/json` (current) | — | **→ Buffering Body** [`_onResponse`](lib/service_client.dart#L517) ([L529–L547](lib/service_client.dart#L529-L547)): restarts stall timer, calls [`_readBody`](lib/service_client.dart#L569-L580) (pauses sub if paused). | — | — | — | — |
| `_send` → 2xx streaming `text/event-stream` (current) | — | **→ Streaming SSE** [`_onResponse`](lib/service_client.dart#L517) ([L548–L557](lib/service_client.dart#L548-L557)): restarts stall timer, `_canRetry = false` ([L552](lib/service_client.dart#L552)), calls [`_listen`](lib/service_client.dart#L586-L607) on [`_decodeEvents`](lib/service_client.dart#L366-L381). | — | — | — | — |
| `_send` → 2xx streaming other/invalid MIME (current) | — | **→ Retry Backoff / Done** [`_onResponse`](lib/service_client.dart#L558-L563) cancels response ([`_cancelResponse`](lib/service_client.dart#L703-L704)), throws `ServiceException`; `try`/`catch` ([L491–L495](lib/service_client.dart#L491-L495)) routes to [`_fail`](lib/service_client.dart#L649-L665). | — | — | — | — |
| `_send` → error or sync throw (current) | — | **→ Retry Backoff / Done** [`_startAttempt`](lib/service_client.dart#L488) ([L502–L504](lib/service_client.dart#L502-L504)) calls [`_fail`](lib/service_client.dart#L649-L665) (non-`Exception` `Error` always goes to **Done**). | — | — | — | — |
| Stream `onData` (current) | — | — | **Stay Buffering Body** [`_listen`](lib/service_client.dart#L592-L595): appends non-empty chunk to `BytesBuilder` ([L576–L577](lib/service_client.dart#L576-L577)), calls [`_restartStallTimer`](lib/service_client.dart#L682-L699). Empty 0-byte chunks are filtered out. | **Stay Streaming SSE** [`_listen`](lib/service_client.dart#L592-L595): forwards decoded `'data: '` map to `_controller.add` ([L555](lib/service_client.dart#L555)), calls [`_restartStallTimer`](lib/service_client.dart#L682-L699). Comments and partial lines do not fire `onData`. | — | — |
| Stream `onError` (current) | — | — | **→ Retry Backoff / Done** [`_listen`](lib/service_client.dart#L596) calls [`_fail`](lib/service_client.dart#L649-L665). | **→ Done** (Failed) [`_listen`](lib/service_client.dart#L596) calls [`_fail`](lib/service_client.dart#L649-L665) (transport or [`_decodeEvents`](lib/service_client.dart#L366-L381) decode error; `_canRetry` is `false`). | — | — |
| Stream `onDone` (current) | — | — | **→ Done** (Succeeded) or **Retry Backoff / Done** [`_listen`](lib/service_client.dart#L597-L604) clears `_subscription`, runs callback in `try`/`catch` ([L599–L603](lib/service_client.dart#L599-L603)): 2xx decodes UTF-8/JSON, adds message(s), calls [`_succeed`](lib/service_client.dart#L641-L644); non-2xx ([L527](lib/service_client.dart#L527)) or decode failure throws to [`_fail`](lib/service_client.dart#L649-L665). | **→ Done** (Succeeded) [`_listen`](lib/service_client.dart#L597-L604) clears `_subscription`, runs [`_succeed`](lib/service_client.dart#L641-L644) in `try`/`catch` ([L599–L603](lib/service_client.dart#L599-L603)): calls `_endAttempt()` and `unawaited(_controller.close())`. | — | — |
| `_deadlineTimer` fires (`timeout`) | — | **→ Retry Backoff / Done** [`_startAttempt`](lib/service_client.dart#L472-L482) → [`_timeOut`](lib/service_client.dart#L667-L668) → [`_fail`](lib/service_client.dart#L649-L665) (`"...did not return any data"`). | **→ Retry Backoff / Done** [`_startAttempt`](lib/service_client.dart#L472-L482) → [`_timeOut`](lib/service_client.dart#L667-L668) → [`_fail`](lib/service_client.dart#L649-L665) (`"...did not complete"`). | **→ Done** (Failed) [`_startAttempt`](lib/service_client.dart#L472-L482) → [`_timeOut`](lib/service_client.dart#L667-L668) → [`_fail`](lib/service_client.dart#L649-L665) (`"...did not complete"`, `_canRetry` is `false`). | — | — |
| `_stallTimer` fires (`streamWaitTimeout`) | — | **→ Retry Backoff / Done** [`_restartStallTimer`](lib/service_client.dart#L690-L698) → [`_timeOut`](lib/service_client.dart#L667-L668) → [`_fail`](lib/service_client.dart#L649-L665) (`"...did not return any data"`). Only fires while unpaused. | **→ Retry Backoff / Done** [`_restartStallTimer`](lib/service_client.dart#L690-L698) → [`_timeOut`](lib/service_client.dart#L667-L668) → [`_fail`](lib/service_client.dart#L649-L665) (`"No data received..."`). Only fires while unpaused. | **→ Done** (Failed) [`_restartStallTimer`](lib/service_client.dart#L690-L698) → [`_timeOut`](lib/service_client.dart#L667-L668) → [`_fail`](lib/service_client.dart#L649-L665) (`"No data received..."`, `_canRetry` is `false`). Only fires while unpaused. | — | — |
| `_retryTimer` fires | — | — | — | — | **→ Awaiting Headers** [`_fail`](lib/service_client.dart#L656) → [`_startAttempt`](lib/service_client.dart#L469-L515): mints `_currentAttempt`, resets `_canRetry`, starts deadline timer (and stall timer if unpaused), calls `_send`. | — |
| `onPause` | — | **Stay Awaiting Headers** [`_pause`](lib/service_client.dart#L609-L623): cancels `_stallTimer`; deferred microtask is a no-op (`_subscription` is `null`, or already paused by [`_listen`](lib/service_client.dart#L606) if headers arrive first). `_deadlineTimer` keeps running. | **Stay Buffering Body** [`_pause`](lib/service_client.dart#L609-L623): cancels `_stallTimer`; queues microtask ([L615–L622](lib/service_client.dart#L615-L622)) to pause `_subscription` if still active, unpaused, and controller paused. `_deadlineTimer` keeps running. | **Stay Streaming SSE** [`_pause`](lib/service_client.dart#L609-L623): cancels `_stallTimer`; queues microtask ([L615–L622](lib/service_client.dart#L615-L622)) to pause `_subscription` if still active, unpaused, and controller paused. `_deadlineTimer` keeps running. | **Stay Retry Backoff** [`_pause`](lib/service_client.dart#L609-L623): cancels inactive `_stallTimer`; microtask no-ops (`_subscription` is `null`). `_retryTimer` keeps running; future attempts honor `_controller.isPaused`. | — |
| `onResume` | — | **Stay Awaiting Headers** [`_resume`](lib/service_client.dart#L625-L628): `_subscription` is `null`; calls [`_restartStallTimer`](lib/service_client.dart#L682-L699) to start fresh stall timer. | **Stay Buffering Body** [`_resume`](lib/service_client.dart#L625-L628): calls `_subscription?.resume()` and [`_restartStallTimer`](lib/service_client.dart#L682-L699). | **Stay Streaming SSE** [`_resume`](lib/service_client.dart#L625-L628): calls `_subscription?.resume()` and [`_restartStallTimer`](lib/service_client.dart#L682-L699). | **Stay Retry Backoff** [`_resume`](lib/service_client.dart#L625-L628): no-op (`_subscription` is `null`, `_currentAttempt` is `null`). | — |
| `onCancel` | — | **→ Done** (Cancelled) [`_cancel`](lib/service_client.dart#L630-L638): cancels timers, clears `_currentAttempt` via `_endAttempt()`, returns `null`. | **→ Done** (Cancelled) [`_cancel`](lib/service_client.dart#L630-L638): detaches `_subscription`, calls `_endAttempt()`, returns `subscription.cancel()` (propagating cancel errors to caller). | **→ Done** (Cancelled) [`_cancel`](lib/service_client.dart#L630-L638): detaches `_subscription`, calls `_endAttempt()`, returns `subscription.cancel()` (propagating cancel errors to caller). | **→ Done** (Cancelled) [`_cancel`](lib/service_client.dart#L630-L638): cancels `_retryTimer`, calls `_endAttempt()`, returns `null`. | **Stay Done** If listener cancels before draining close/error, [`_cancel`](lib/service_client.dart#L630-L638) is an idempotent no-op returning `null`. |
| Stale `_send` response (`!identical`) | — | **Stay Awaiting Headers** [`_startAttempt`](lib/service_client.dart#L496-L500): calls [`_cancelResponse`](lib/service_client.dart#L703-L704) with `.ignoreExceptions()`. | **Stay Buffering Body** [`_startAttempt`](lib/service_client.dart#L496-L500): calls [`_cancelResponse`](lib/service_client.dart#L703-L704) with `.ignoreExceptions()`. | **Stay Streaming SSE** [`_startAttempt`](lib/service_client.dart#L496-L500): calls [`_cancelResponse`](lib/service_client.dart#L703-L704) with `.ignoreExceptions()`. | **Stay Retry Backoff** [`_startAttempt`](lib/service_client.dart#L496-L500): calls [`_cancelResponse`](lib/service_client.dart#L703-L704) with `.ignoreExceptions()`. | **Stay Done** [`_startAttempt`](lib/service_client.dart#L496-L500): calls [`_cancelResponse`](lib/service_client.dart#L703-L704) with `.ignoreExceptions()`. |
| Stale `_send` error (`!identical`) | — | **Stay Awaiting Headers** [`_startAttempt`](lib/service_client.dart#L505-L511): ignores `Exception`; rethrows `Error` uncaught ([L510](lib/service_client.dart#L510)). | **Stay Buffering Body** [`_startAttempt`](lib/service_client.dart#L505-L511): ignores `Exception`; rethrows `Error` uncaught ([L510](lib/service_client.dart#L510)). | **Stay Streaming SSE** [`_startAttempt`](lib/service_client.dart#L505-L511): ignores `Exception`; rethrows `Error` uncaught ([L510](lib/service_client.dart#L510)). | **Stay Retry Backoff** [`_startAttempt`](lib/service_client.dart#L505-L511): ignores `Exception`; rethrows `Error` uncaught ([L510](lib/service_client.dart#L510)). | **Stay Done** [`_startAttempt`](lib/service_client.dart#L505-L511): ignores `Exception`; rethrows `Error` uncaught ([L510](lib/service_client.dart#L510)). |

### Shared Transition Helpers

- [`_endAttempt`](lib/service_client.dart#L672-L678): clears
  `_currentAttempt = null`, cancels `_deadlineTimer` and `_stallTimer`, cancels
  `_subscription` with [`ignoreExceptions`](lib/service_client.dart#L722-L726)
  (swallowing `Exception`s while letting `Error`s surface), and sets
  `_subscription = null`. By contrast,
  [`_cancel`](lib/service_client.dart#L630-L638) detaches `_subscription` first
  and returns `subscription?.cancel()` directly so explicit cancellation errors
  reach the caller.
- [`_restartStallTimer`](lib/service_client.dart#L682-L699): returns early if
  `_stallTimeout == null || _currentAttempt == null || _controller.isPaused`
  ([L684–L688](lib/service_client.dart#L684-L688)); otherwise cancels any
  running `_stallTimer` and arms a fresh timer.

## Two Subtle Mechanisms in `_Call`

### 1. `_currentAttempt` Identity Guard

Because `http.Client.send` cannot be aborted when an attempt times out or is
cancelled ([L484–L486](lib/service_client.dart#L484-L486)), an abandoned
attempt's `_send` future may still settle later, including after a retry has
already started a *new* attempt.

[`_startAttempt`](lib/service_client.dart#L470) therefore assigns a fresh
`Object()` token (`final attempt = _currentAttempt = Object()`) and captures
`attempt` in the `_send` callbacks ([L490](lib/service_client.dart#L490),
[L503](lib/service_client.dart#L503)).
[`_endAttempt`](lib/service_client.dart#L673) sets `_currentAttempt = null`.
Using object identity instead of a boolean ensures a late callback from attempt
1 cannot interfere with attempt 2:

- A late `_send` response is drained immediately via
  `_cancelResponse(response).ignoreExceptions()`
  ([L499](lib/service_client.dart#L499)) to release the HTTP connection.
- A late `_send` `Exception` is ignored, while a non-`Exception` `Error` is
  rethrown uncaught ([L505–L511](lib/service_client.dart#L505-L511)) so
  programming bugs are not hidden.

### 2. One-Microtask Deferred `_pause`

When the caller pauses the stream, [`_pause`](lib/service_client.dart#L609-L623)
cancels `_stallTimer` immediately ([L610](lib/service_client.dart#L610)) so
paused time never counts against `streamWaitTimeout`, but defers
`subscription.pause()` by one microtask via `scheduleMicrotask`
([L615–L622](lib/service_client.dart#L615-L622)).

This avoids a false `timeout` on an already-finished stream: if the listener
calls `pause()` inside `onData` on the final SSE event while the response
stream's `onDone` is already queued behind it, pausing synchronously would hold
`onDone` back and leave `_deadlineTimer` ticking while paused. Deferring by one
microtask lets `onDone` run first, call
[`_succeed`](lib/service_client.dart#L641-L644), and cancel `_deadlineTimer`.

When the microtask executes, three guards
([L617–L619](lib/service_client.dart#L617-L619)) handle intervening events:

- `subscription != null`: skips if the attempt ended (`_succeed`, `_fail`, or
  `_cancel`) before the microtask ran.
- `!subscription.isPaused`: avoids double-pausing (Dart's
  `StreamSubscription.pause` is reference-counted) if
  [`_listen`](lib/service_client.dart#L606) or an earlier pause microtask
  already paused it.
- `_controller.isPaused`: skips if [`_resume`](lib/service_client.dart#L625)
  ran before the microtask fired.

# `ServiceClient` State Machine (`_Call`)

This document describes the state machine implemented by
[`_Call`](lib/service_client.dart#L407-L701) in
[`lib/service_client.dart`](lib/service_client.dart). Both unary calls
([`_makeRequest`](lib/service_client.dart#L303-L319), which subscribes
immediately via `.messages.single`) and streaming calls
([`_makeStreamingRequest`](lib/service_client.dart#L325-L346), which returns
`.messages` for the caller to listen to) run on this same machine.

Every external callback — listener lifecycle hooks, `http.Client.send`
settlements, response stream events, and timers — is handled by a synchronous
method with no `await`, so `_Call`'s state cannot change mid-transition
([L403–L406](lib/service_client.dart#L403-L406)).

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
[`_hasResponse`](lib/service_client.dart#L468) is a purely computed getter
(`_subscription != null`), used only in timer callbacks to select the
`TimeoutException` message.

Each state and orthogonal dock card maps 1-to-1 to a top-level `group(...)` in
[`service_client_lifecycle_test.dart`](test/service_client_lifecycle_test.dart):

| State / Dock Card | Composite Scope | `_currentAttempt` | `_canRetry` | `_subscription` | Active timers | Entered by | Test group (`test/service_client_lifecycle_test.dart`) |
|---|---|---|---|---|---|---|---|
| *(pre-`_Call`)* | — | — | — | — | — | [`ServiceClient`](lib/service_client.dart#L162-L274) methods | [`Parameter Validation and Method Wiring`](test/service_client_lifecycle_test.dart#L74) |
| **Waiting for Listen** | top-level | `null` | `true` | `null` | none | [`_Call`](lib/service_client.dart#L442-L460) constructor | [`Waiting for Listen`](test/service_client_lifecycle_test.dart#L284) |
| **Awaiting Headers** | **Active Attempt** › **Retryable** | token | `true` | `null` | `_deadlineTimer`¹, `_stallTimer`² | [`_startAttempt`](lib/service_client.dart#L470-L516) | [`Awaiting Headers`](test/service_client_lifecycle_test.dart#L337) |
| **Buffering Body** | **Active Attempt** › **Retryable** | token | `true` | non-empty bytes | `_deadlineTimer`¹, `_stallTimer`² | [`_onResponse`](lib/service_client.dart#L518-L548) → [`_readBody`](lib/service_client.dart#L570-L581) | [`Buffering Body`](test/service_client_lifecycle_test.dart#L723) |
| **Streaming SSE** | **Active Attempt** *(no retry)* | token | `false` | decoded SSE maps | `_deadlineTimer`¹, `_stallTimer`² | [`_onResponse`](lib/service_client.dart#L549-L558) → [`_listen`](lib/service_client.dart#L587-L608) | [`Streaming SSE`](test/service_client_lifecycle_test.dart#L1208) |
| **Retry Backoff** | top-level | `null` | `true` | `null` | `_retryTimer` | [`_fail`](lib/service_client.dart#L657) | [`Retry Backoff`](test/service_client_lifecycle_test.dart#L1809) |
| **Done** *(Succeeded / Failed / Cancelled)* | top-level (terminal) | `null` | last value | `null` | none | [`_succeed`](lib/service_client.dart#L642-L645), [`_fail`](lib/service_client.dart#L664-L665), [`_cancel`](lib/service_client.dart#L631-L639) | [`Done`](test/service_client_lifecycle_test.dart#L2120) |
| **Abandoned Attempts and Cleanup** *(dock)* | orthogonal (all states) | `!identical` guard | — | — | — | [`_startAttempt`](lib/service_client.dart#L491-L513), [`_endAttempt`](lib/service_client.dart#L673-L679), [`_cancel`](lib/service_client.dart#L631-L639) | [`Abandoned Attempts and Cleanup`](test/service_client_lifecycle_test.dart#L2161) |
| **Pause and Resume** *(dock)* | orthogonal (`_controller.isPaused`) | any | — | paused via microtask / `_listen` | `_stallTimer` stopped; `_deadlineTimer` & `_retryTimer` run | [`_pause`](lib/service_client.dart#L610-L624), [`_resume`](lib/service_client.dart#L626-L629), [`_listen`](lib/service_client.dart#L607) | [`Pause and Resume`](test/service_client_lifecycle_test.dart#L2444) |
| **Timers and Timeout Messages** *(dock)* | **Active Attempt** & **Retry Backoff** | — | — | — | `_deadlineTimer`¹, `_stallTimer`², `_retryTimer` | [`_startAttempt`](lib/service_client.dart#L473-L484), [`_restartStallTimer`](lib/service_client.dart#L683-L700), [`_fail`](lib/service_client.dart#L657) | *(tested across state groups)* |

- ¹ Active when `_timeout != null`; resets per attempt and **counts paused
  time**.
- ² Active when `_stallTimeout != null` and `!_controller.isPaused` (always
  `null` for unary calls); **does not count paused time**.

## Event × State Transition Matrix

Conventions:

- `—` means the event cannot occur in that state for the current attempt.
- **→ Retry Backoff / Done** means [`_fail`](lib/service_client.dart#L650-L666)
  runs [`_endAttempt`](lib/service_client.dart#L673-L679), then evaluates
  `_canRetry && error is Exception && _retry.isRetryable(error) &&
  _delays.moveNext()` inside `try`/`catch`
  ([L652–L663](lib/service_client.dart#L652-L663)): if all hold, it enters
  **Retry Backoff** (`_retryTimer = Timer(_delays.current, _startAttempt)`);
  otherwise — or if the retry check throws, replacing `(error, stackTrace)`
  with the thrown error — it calls `_controller.addError` and
  `unawaited(_controller.close())` (**Done**, Failed).

| Event | Waiting for Listen | Awaiting Headers | Buffering Body | Streaming SSE | Retry Backoff | Done |
|---|---|---|---|---|---|---|
| `onListen` | **→ Awaiting Headers** [`onListen`](lib/service_client.dart#L452-L459) → [`_startAttempt`](lib/service_client.dart#L470-L516): binds pause/resume/cancel, inits `_delays`, mints `_currentAttempt`, starts timers, calls `_send`. | — | — | — | — | — |
| `_send` → non-2xx response (current) | — | **→ Buffering Body** [`_onResponse`](lib/service_client.dart#L518) ([L520–L529](lib/service_client.dart#L520-L529)): restarts stall timer, calls [`_readBody`](lib/service_client.dart#L570-L581) (pauses sub if paused). | — | — | — | — |
| `_send` → 2xx unary or streaming `application/json` (current) | — | **→ Buffering Body** [`_onResponse`](lib/service_client.dart#L518) ([L530–L548](lib/service_client.dart#L530-L548)): restarts stall timer, calls [`_readBody`](lib/service_client.dart#L570-L581) (pauses sub if paused). | — | — | — | — |
| `_send` → 2xx streaming `text/event-stream` (current) | — | **→ Streaming SSE** [`_onResponse`](lib/service_client.dart#L518) ([L549–L558](lib/service_client.dart#L549-L558)): restarts stall timer, `_canRetry = false` ([L553](lib/service_client.dart#L553)), calls [`_listen`](lib/service_client.dart#L587-L608) on [`_decodeEvents`](lib/service_client.dart#L366-L382). | — | — | — | — |
| `_send` → 2xx streaming other/invalid MIME (current) | — | **→ Retry Backoff / Done** [`_onResponse`](lib/service_client.dart#L559-L564) cancels response ([`_cancelResponse`](lib/service_client.dart#L704-L705)), throws `ServiceException`; `try`/`catch` ([L492–L496](lib/service_client.dart#L492-L496)) routes to [`_fail`](lib/service_client.dart#L650-L666). | — | — | — | — |
| `_send` → error or sync throw (current) | — | **→ Retry Backoff / Done** [`_startAttempt`](lib/service_client.dart#L489) ([L503–L505](lib/service_client.dart#L503-L505)) calls [`_fail`](lib/service_client.dart#L650-L666) (non-`Exception` `Error` always goes to **Done**). | — | — | — | — |
| Stream `onData` (current) | — | — | **Stay Buffering Body** [`_listen`](lib/service_client.dart#L593-L596): appends non-empty chunk to `BytesBuilder` ([L577–L578](lib/service_client.dart#L577-L578)), calls [`_restartStallTimer`](lib/service_client.dart#L683-L700). Empty 0-byte chunks are filtered out. | **Stay Streaming SSE** [`_listen`](lib/service_client.dart#L593-L596): forwards decoded `'data: '` map to `_controller.add` ([L556](lib/service_client.dart#L556)), calls [`_restartStallTimer`](lib/service_client.dart#L683-L700). Comments and partial lines do not fire `onData`. | — | — |
| Stream `onError` (current) | — | — | **→ Retry Backoff / Done** [`_listen`](lib/service_client.dart#L597) calls [`_fail`](lib/service_client.dart#L650-L666). | **→ Done** (Failed) [`_listen`](lib/service_client.dart#L597) calls [`_fail`](lib/service_client.dart#L650-L666) (transport or [`_decodeEvents`](lib/service_client.dart#L366-L382) decode error; `_canRetry` is `false`). | — | — |
| Stream `onDone` (current) | — | — | **→ Done** (Succeeded) or **Retry Backoff / Done** [`_listen`](lib/service_client.dart#L598-L605) clears `_subscription`, runs callback in `try`/`catch` ([L600–L604](lib/service_client.dart#L600-L604)): 2xx decodes UTF-8/JSON, adds message(s), calls [`_succeed`](lib/service_client.dart#L642-L645); non-2xx ([L528](lib/service_client.dart#L528)) or decode/cast failure throws to [`_fail`](lib/service_client.dart#L650-L666). | **→ Done** (Succeeded) [`_listen`](lib/service_client.dart#L598-L605) clears `_subscription`, runs [`_succeed`](lib/service_client.dart#L642-L645) in `try`/`catch` ([L600–L604](lib/service_client.dart#L600-L604)): calls `_endAttempt()` and `unawaited(_controller.close())`. | — | — |
| `_deadlineTimer` fires (`timeout`) | — | **→ Retry Backoff / Done** [`_startAttempt`](lib/service_client.dart#L473-L483) → [`_timeOut`](lib/service_client.dart#L668-L669) → [`_fail`](lib/service_client.dart#L650-L666) (`"...did not return any data"`). | **→ Retry Backoff / Done** [`_startAttempt`](lib/service_client.dart#L473-L483) → [`_timeOut`](lib/service_client.dart#L668-L669) → [`_fail`](lib/service_client.dart#L650-L666) (`"...did not complete"`). | **→ Done** (Failed) [`_startAttempt`](lib/service_client.dart#L473-L483) → [`_timeOut`](lib/service_client.dart#L668-L669) → [`_fail`](lib/service_client.dart#L650-L666) (`"...did not complete"`, `_canRetry` is `false`). | — | — |
| `_stallTimer` fires (`streamWaitTimeout`) | — | **→ Retry Backoff / Done** [`_restartStallTimer`](lib/service_client.dart#L691-L699) → [`_timeOut`](lib/service_client.dart#L668-L669) → [`_fail`](lib/service_client.dart#L650-L666) (`"...did not return any data"`). Only fires while unpaused. | **→ Retry Backoff / Done** [`_restartStallTimer`](lib/service_client.dart#L691-L699) → [`_timeOut`](lib/service_client.dart#L668-L669) → [`_fail`](lib/service_client.dart#L650-L666) (`"No data received..."`). Only fires while unpaused. | **→ Done** (Failed) [`_restartStallTimer`](lib/service_client.dart#L691-L699) → [`_timeOut`](lib/service_client.dart#L668-L669) → [`_fail`](lib/service_client.dart#L650-L666) (`"No data received..."`, `_canRetry` is `false`). Only fires while unpaused. | — | — |
| `_retryTimer` fires | — | — | — | — | **→ Awaiting Headers** [`_fail`](lib/service_client.dart#L657) → [`_startAttempt`](lib/service_client.dart#L470-L516): mints `_currentAttempt`, resets `_canRetry`, starts deadline timer (and stall timer if unpaused), calls `_send`. | — |
| `onPause` | — | **Stay Awaiting Headers** [`_pause`](lib/service_client.dart#L610-L624): cancels `_stallTimer`; deferred microtask is a no-op (`_subscription` is `null`, or already paused by [`_listen`](lib/service_client.dart#L607) if headers arrive first). `_deadlineTimer` keeps running. | **Stay Buffering Body** [`_pause`](lib/service_client.dart#L610-L624): cancels `_stallTimer`; queues microtask ([L616–L623](lib/service_client.dart#L616-L623)) to pause `_subscription` if still active, unpaused, and controller paused. `_deadlineTimer` keeps running. | **Stay Streaming SSE** [`_pause`](lib/service_client.dart#L610-L624): cancels `_stallTimer`; queues microtask ([L616–L623](lib/service_client.dart#L616-L623)) to pause `_subscription` if still active, unpaused, and controller paused. `_deadlineTimer` keeps running. | **Stay Retry Backoff** [`_pause`](lib/service_client.dart#L610-L624): cancels inactive `_stallTimer`; microtask no-ops (`_subscription` is `null`). `_retryTimer` keeps running; future attempts honor `_controller.isPaused`. | — |
| `onResume` | — | **Stay Awaiting Headers** [`_resume`](lib/service_client.dart#L626-L629): `_subscription` is `null`; calls [`_restartStallTimer`](lib/service_client.dart#L683-L700) to start fresh stall timer. | **Stay Buffering Body** [`_resume`](lib/service_client.dart#L626-L629): calls `_subscription?.resume()` and [`_restartStallTimer`](lib/service_client.dart#L683-L700). | **Stay Streaming SSE** [`_resume`](lib/service_client.dart#L626-L629): calls `_subscription?.resume()` and [`_restartStallTimer`](lib/service_client.dart#L683-L700). | **Stay Retry Backoff** [`_resume`](lib/service_client.dart#L626-L629): no-op (`_subscription` is `null`, `_currentAttempt` is `null`). | — |
| `onCancel` | — | **→ Done** (Cancelled) [`_cancel`](lib/service_client.dart#L631-L639): cancels timers, clears `_currentAttempt` via `_endAttempt()`, returns `null`. | **→ Done** (Cancelled) [`_cancel`](lib/service_client.dart#L631-L639): detaches `_subscription`, calls `_endAttempt()`, returns `subscription.cancel()` (propagating cancel errors to caller). | **→ Done** (Cancelled) [`_cancel`](lib/service_client.dart#L631-L639): detaches `_subscription`, calls `_endAttempt()`, returns `subscription.cancel()` (propagating cancel errors to caller). | **→ Done** (Cancelled) [`_cancel`](lib/service_client.dart#L631-L639): cancels `_retryTimer`, calls `_endAttempt()`, returns `null`. | **Stay Done** If listener cancels before draining close/error, [`_cancel`](lib/service_client.dart#L631-L639) is an idempotent no-op returning `null`. |
| Stale `_send` response (`!identical`) | — | **Stay Awaiting Headers** [`_startAttempt`](lib/service_client.dart#L497-L501): calls [`_cancelResponse`](lib/service_client.dart#L704-L705) with `.ignoreExceptions()`. | **Stay Buffering Body** [`_startAttempt`](lib/service_client.dart#L497-L501): calls [`_cancelResponse`](lib/service_client.dart#L704-L705) with `.ignoreExceptions()`. | **Stay Streaming SSE** [`_startAttempt`](lib/service_client.dart#L497-L501): calls [`_cancelResponse`](lib/service_client.dart#L704-L705) with `.ignoreExceptions()`. | **Stay Retry Backoff** [`_startAttempt`](lib/service_client.dart#L497-L501): calls [`_cancelResponse`](lib/service_client.dart#L704-L705) with `.ignoreExceptions()`. | **Stay Done** [`_startAttempt`](lib/service_client.dart#L497-L501): calls [`_cancelResponse`](lib/service_client.dart#L704-L705) with `.ignoreExceptions()`. |
| Stale `_send` error (`!identical`) | — | **Stay Awaiting Headers** [`_startAttempt`](lib/service_client.dart#L506-L512): ignores `Exception`; rethrows `Error` uncaught ([L511](lib/service_client.dart#L511)). | **Stay Buffering Body** [`_startAttempt`](lib/service_client.dart#L506-L512): ignores `Exception`; rethrows `Error` uncaught ([L511](lib/service_client.dart#L511)). | **Stay Streaming SSE** [`_startAttempt`](lib/service_client.dart#L506-L512): ignores `Exception`; rethrows `Error` uncaught ([L511](lib/service_client.dart#L511)). | **Stay Retry Backoff** [`_startAttempt`](lib/service_client.dart#L506-L512): ignores `Exception`; rethrows `Error` uncaught ([L511](lib/service_client.dart#L511)). | **Stay Done** [`_startAttempt`](lib/service_client.dart#L506-L512): ignores `Exception`; rethrows `Error` uncaught ([L511](lib/service_client.dart#L511)). |

### Shared Transition Helpers

- [`_endAttempt`](lib/service_client.dart#L673-L679): clears
  `_currentAttempt = null`, cancels `_deadlineTimer` and `_stallTimer`, cancels
  `_subscription` with [`ignoreExceptions`](lib/service_client.dart#L711-L715)
  (swallowing `Exception`s while letting `Error`s surface), and sets
  `_subscription = null`. By contrast,
  [`_cancel`](lib/service_client.dart#L631-L639) detaches `_subscription` first
  and returns `subscription?.cancel()` directly so explicit cancellation errors
  reach the caller.
- [`_restartStallTimer`](lib/service_client.dart#L683-L700): returns early if
  `_stallTimeout == null || _currentAttempt == null || _controller.isPaused`
  ([L685–L689](lib/service_client.dart#L685-L689)); otherwise cancels any
  running `_stallTimer` and arms a fresh timer.

## Two Subtle Mechanisms in `_Call`

### 1. `_currentAttempt` Identity Guard

Because `http.Client.send` cannot be aborted when an attempt times out or is
cancelled ([L485–L487](lib/service_client.dart#L485-L487)), an abandoned
attempt's `_send` future may still settle later, including after a retry has
already started a *new* attempt.

[`_startAttempt`](lib/service_client.dart#L471) therefore assigns a fresh
`Object()` token (`final attempt = _currentAttempt = Object()`) and captures
`attempt` in the `_send` callbacks ([L491](lib/service_client.dart#L491),
[L504](lib/service_client.dart#L504)).
[`_endAttempt`](lib/service_client.dart#L674) sets `_currentAttempt = null`.
Using object identity instead of a boolean ensures a late callback from attempt
1 cannot interfere with attempt 2:

- A late `_send` response is drained immediately via
  `_cancelResponse(response).ignoreExceptions()`
  ([L500](lib/service_client.dart#L500)) to release the HTTP connection.
- A late `_send` `Exception` is ignored, while a non-`Exception` `Error` is
  rethrown uncaught ([L506–L512](lib/service_client.dart#L506-L512)) so
  programming bugs are not hidden.

### 2. One-Microtask Deferred `_pause`

When the caller pauses the stream, [`_pause`](lib/service_client.dart#L610-L624)
cancels `_stallTimer` immediately ([L611](lib/service_client.dart#L611)) so
paused time never counts against `streamWaitTimeout`, but defers
`subscription.pause()` by one microtask via `scheduleMicrotask`
([L616–L623](lib/service_client.dart#L616-L623)).

This avoids a false `timeout` on an already-finished stream: if the listener
calls `pause()` inside `onData` on the final SSE event while the upstream
`onDone` is already queued behind it, pausing synchronously would hold `onDone`
back and leave `_deadlineTimer` ticking while paused. Deferring by one
microtask lets `onDone` run first, call
[`_succeed`](lib/service_client.dart#L642-L645), and cancel `_deadlineTimer`.

When the microtask executes, three guards
([L618–L620](lib/service_client.dart#L618-L620)) handle intervening events:

- `subscription != null`: skips if the attempt ended (`_succeed`, `_fail`, or
  `_cancel`) before the microtask ran.
- `!subscription.isPaused`: avoids double-pausing (Dart's
  `StreamSubscription.pause` is reference-counted) if
  [`_listen`](lib/service_client.dart#L607) or an earlier pause microtask
  already paused it.
- `_controller.isPaused`: skips if [`_resume`](lib/service_client.dart#L626)
  ran before the microtask fired.

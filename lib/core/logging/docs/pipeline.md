# Reporting pipeline

Scope: the typed event vocabulary, the facade, and which records reach Sentry as
events. Read before adding an event, a sink, or a caller of `AppLog`. Paths are
relative to `lib/core/logging/`, then to the repository root.

The facade is pure Dart (no Firebase, no network) so the privacy rules are unit-testable with a
fake sink; the Sentry sink, its policy and the startup wiring are the files that know about the
SDK.

## Responsibility

- Define the closed event vocabulary as typed Dart classes.
- Derive and carry the launch identifiers: `session_id`, `support_code`, `user_ref`, build.
- Enforce the breadcrumb allowlist before a record reaches any sink.
- Hand records to `LogSink` implementations. `ConsoleSink` prints in debug; `SentrySink`
  forwards to Sentry. Sinks own the side effects.
- Own the Sentry configuration and the null-safe accessor the rest of the app reports
  through.

## Entry points

Start at the facade and the sink seam; list the current files with
`find lib/core/logging -name '*.dart' | sort`:

- `app_log.dart` — `AppLog`, the seam: `event`, `error`, `routeChanged`, `setUserRef`,
  `flush`, `breadcrumbs`.
- `log_sink.dart` — `LogSink` and the debug-only `ConsoleSink`.
- `log_record.dart`, `app_event.dart` and `session_context.dart` — one event plus the session
  snapshot (`LogRecord.toMap()` is the only serialisation boundary), the sealed `AppEvent`
  vocabulary, and the immutable launch identifiers with their pure id helpers.
- `redaction.dart` — the allowlist and redactions every record passes through (see
  `docs/redaction.md`).
- `sentry_sink.dart` and `sentry_policy.dart` — one breadcrumb per record, with errors and
  warnings also events; the level mapping, scope tags and the second line of defence (see
  `docs/redaction.md`).
- `sentry_startup.dart` and `diagnostics.dart` — Sentry option values and build identity,
  the null-safe accessor, the auth-outcome mapping and the launch composition.
- `../router.dart` and `../../common/widgets/support_code_tile.dart` — `RouteChangeRecorder`
  (one `routeChanged` per visible route pattern change) and `SupportCodeTile` (the
  six-character code with a copy action).

## Invariants

- **Nothing here throws.** A sink that throws, or an error object whose `toString()` throws,
  cannot change the caller's decision. `AppLog.flush` is the only method that returns a
  future, and it swallows sink failures too.
- **`clean` belongs only to `sessionEnd`;** `min`/`running`/`reason` only to `updateGate`.
  The wire-key contract is `logRecordKeys` plus the shape `toMap()` writes; see
  `docs/redaction.md`.
- **The facade's breadcrumb ring and Sentry's breadcrumb buffer are separate 30s.**
  `AppLog.maxBreadcrumbs` caps the in-memory ring that `AppLog.breadcrumbs` exposes (oldest
  dropped, errors excluded); the Sentry option `maxBreadcrumbs: 30` caps the SDK scope. The
  Sentry trail is built by `SentrySink` from every record, so the ring is no longer its source.
- **`SessionContext` is immutable.** `AppLog` replaces it on auth/route changes; each
  `LogRecord` carries the snapshot from when it was emitted.
- **`ConsoleSink(enabled: …)` takes the debug gate as an argument** (the composition root
  passes `kDebugMode`), so the branch is testable in a VM test. Release builds pass `false`.
- `test/no_debug_print_test.dart` scans every `lib/**/*.dart` for `debugPrint`,
  `debugPrintStack` and `developer.log`, and skips `log_sink.dart` by path. Profile errors
  report `profile-load-failed` through `AppLog`; no `debugPrint` remains outside
  `log_sink.dart`.
- **Every record is a Sentry breadcrumb; only the diagnostic families are events.**
  `ErrorEvent` → `error`; `FirestoreErrorEvent`, a failed `AuthStateEvent` and an
  `UpdateGateEvent` with `result: failedOpen` → `warning`; everything else → `info`, breadcrumb
  only. Capturing every info record would spend the free error quota on route changes, while a
  warning is queryable on demand — a gate that silently fails open is exactly what an agent
  needs to find afterwards.
- **The scope is written from the record's own session**, not from a second writer: the auth
  listener calls `setUserRef` and then emits an `AuthStateEvent`, so both the `user_ref` tag and
  `SentryUser` follow on sign-in and clear on sign-out. `scopeTagsFor` uses the same six tag
  names, passes `route` through `redactRoute` and emits `user_ref` only when `isUserRef` accepts
  it. When `user_ref` is absent — signed out or an invalid hand-built value — `LiveSentryTransport`
  removes the tag and clears `SentryUser` instead of leaving the previous account's reference
  behind.

## Data flow

`lib/main.dart` installs the path strategy and the deep-link service, then either runs the startup
directly (empty DSN) or calls `SentryFlutter.init` with `appRunner` bound to the same startup.
The startup creates one `SessionContext.create(...)` per launch and an `AppLog` with
`ConsoleSink` and, when a DSN exists, `SentrySink`, and registers it in the locator. `startApp`
seeds the session route from the resolved start location — a queued Universal Link, else the
platform's initial route (the browser path and query on web), else `/` — and emits
`sessionStart`; `RouteChangeRecorder` reports later visible-route pattern changes (including
returns from pushed pages and redirect destinations), and the auth listener reports the
transition. `LogRecord.toMap()` is what a sink serialises, `SentrySink` maps it to a
breadcrumb (and an event for errors/warnings), and Sentry's `beforeSend`/`beforeBreadcrumb`
re-check the allowlist.

## How it is tested

Tests live under `test/core/logging/`; no Firebase, literals bound to `const` variables,
`getIt` only where the seam requires it and always `await getIt.reset()` first.
List the current files with `find test/core/logging -name '*_test.dart' | sort`; each file
is named for the unit under test, and each test for the behaviour it pins.

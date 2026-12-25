import 'dart:async';

import 'package:sentry_flutter/sentry_flutter.dart';

import 'log_record.dart';
import 'log_sink.dart';
import 'sentry_policy.dart';
import 'session_context.dart';

/// The Sentry calls the sink needs.
///
/// An interface, not a static reference, so the mapping can be asserted in a VM
/// test without an SDK transport.
abstract class SentryTransport {
  /// Applies scope values for [session] to the SDK scope.
  ///
  /// [session] is unsanitised and may be hand-built: an implementation must
  /// derive its tags and user reference through `scopeTagsFor` rather than
  /// reading `session.route` or `session.userRef` directly.
  void applyScope(SessionContext session);

  /// Adds one breadcrumb.
  void addBreadcrumb(Breadcrumb breadcrumb);

  /// Captures one event; [stackTrace] travels separately from the event.
  void captureEvent(SentryEvent event, {StackTrace? stackTrace});

  /// Delivers everything buffered.
  Future<void> flush();
}

/// The production transport, backed by the `sentry_flutter` statics.
///
/// Breadcrumbs live in the SDK's scope and travel with the next event;
/// `captureEvent` and `addBreadcrumb` enqueue synchronously, so there is no
/// buffer here to drain. `sentry` 10.2 has no static `flush` (only `close()`,
/// which tears the client down), so [flush] is intentionally inert; the SDK
/// owns delivery, and the `LogSink` contract keeps the method for sinks that do
/// buffer.
class LiveSentryTransport implements SentryTransport {
  /// Creates the live transport.
  ///
  /// [configureScope] defaults to [Sentry.configureScope]; tests inject it so
  /// they can apply a real [Scope] without initialising the SDK.
  LiveSentryTransport({
    FutureOr<void> Function(ScopeCallback callback)? configureScope,
  }) : _configureScope = configureScope ?? Sentry.configureScope;

  final FutureOr<void> Function(ScopeCallback callback) _configureScope;

  @override
  void applyScope(SessionContext session) {
    final tags = scopeTagsFor(session);
    _configureScope((scope) {
      for (final entry in tags.entries) {
        scope.setTag(entry.key, entry.value);
      }
      if (!tags.containsKey('user_ref')) {
        scope.removeTag('user_ref');
      }
      final userRef = tags['user_ref'];
      scope.setUser(userRef == null ? null : SentryUser(id: userRef));
    });
  }

  @override
  void addBreadcrumb(Breadcrumb breadcrumb) {
    Sentry.addBreadcrumb(breadcrumb);
  }

  @override
  void captureEvent(SentryEvent event, {StackTrace? stackTrace}) {
    Sentry.captureEvent(event, stackTrace: stackTrace);
  }

  @override
  Future<void> flush() async {}
}

/// Reports the facade's records to Sentry.
///
/// Every record is a breadcrumb; the error and warning families are also
/// events (see [shouldCapture]). The scope is written from the record's own
/// session snapshot through `scopeTagsFor`, so the route is redacted and an
/// invalid `user_ref` is never applied; `setUserRef` reaches Sentry without
/// the facade having to notify sinks.
///
/// The transport calls are not awaited: the SDK runs their synchronous prefix
/// (enqueueing) before its first `await`, so the scope write is visible to the
/// breadcrumb and the event that follow. A failure after that point would be
/// the SDK's own async error, not this sink's.
class SentrySink implements LogSink {
  SentrySink(this._transport);

  final SentryTransport _transport;

  /// The session the scope was last written from.
  SessionContext? _applied;

  @override
  void add(LogRecord record) {
    try {
      if (_applied != record.session) {
        _transport.applyScope(record.session);
        _applied = record.session;
      }
      final fields = record.toMap();
      _transport.addBreadcrumb(sentryBreadcrumbFor(record, fields));
      if (shouldCapture(record)) {
        _transport.captureEvent(
          sentryEventFor(record, fields),
          stackTrace: record.stackTrace,
        );
      }
    } catch (_) {
      // A sink must never change the caller's decision.
    }
  }

  @override
  Future<void> flush() async {
    try {
      await _transport.flush();
    } catch (_) {
      // A sink must never change the caller's decision.
    }
  }
}

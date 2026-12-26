import 'package:wishtogether/core/logging/session_context.dart';

import 'recording_sink.dart';

/// A valid derived user reference shared by the Sentry tests.
const String userRef = '0123456789ab';

/// The signed-in root route.
const String rootRoute = '/';

/// A raw uid value that must never reach a wire field as a user reference.
const String rawUid = 'abc123DEF456ghi789JKL012mno3';

/// A 12-character value that fails `isUserRef` (not lowercase hex).
const String malformedUserRef = 'ABCDEF123456';

/// An id-bearing route that `redactRoute` masks to `/wishlist/:id`.
const String unsafeRoute = '/wishlist/abc123?tab=1#frag';

/// Builds a session with [testSession]'s identity fields but raw route/userRef.
SessionContext handBuiltSession({String? ref, String route = rootRoute}) =>
    SessionContext(
      sessionId: testSession.sessionId,
      supportCode: testSession.supportCode,
      build: testSession.build,
      platform: testSession.platform,
      userRef: ref,
      route: route,
    );

/// A hand-built context with an id-bearing route and a raw-uid `userRef`.
final SessionContext unsafeSession = handBuiltSession(
  ref: rawUid,
  route: unsafeRoute,
);

/// A hand-built context with a malformed `userRef` and an id-bearing route.
final SessionContext malformedSession = handBuiltSession(
  ref: malformedUserRef,
  route: unsafeRoute,
);

/// A hand-built context with a valid user reference and an id-bearing route.
final SessionContext idRouteSafeUserSession = handBuiltSession(
  ref: userRef,
  route: unsafeRoute,
);

/// A hand-built context with a raw-uid user reference and a safe route.
final SessionContext safeRouteRawUserSession = handBuiltSession(ref: rawUid);

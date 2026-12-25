import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:wishtogether/core/entity_edit_page.dart';
import 'package:wishtogether/core/logging/app_event.dart';
import 'package:wishtogether/core/logging/app_log.dart';
import 'package:wishtogether/core/logging/diagnostics.dart';
import 'package:wishtogether/core/logging/redaction.dart';
import 'package:wishtogether/core/route_error_page.dart';
import 'package:wishtogether/core/route_state.dart';
import 'package:wishtogether/core/service_locator.dart';
import 'package:wishtogether/features/auth/data/user_repository.dart';
import 'package:wishtogether/features/auth/domain/auth_session.dart';
import 'package:wishtogether/features/auth/presentation/home_page.dart';
import 'package:wishtogether/features/auth/presentation/login_page.dart';
import 'package:wishtogether/features/auth/presentation/verification_page.dart';
import 'package:wishtogether/features/group/presentation/group_details_page.dart';
import 'package:wishtogether/features/group/presentation/group_form_page.dart';
import 'package:wishtogether/features/group/presentation/join_group_page.dart';
import 'package:wishtogether/features/auth/presentation/profile_page.dart';
import 'package:wishtogether/features/wishlist/presentation/wishlist_form_page.dart';
import 'package:wishtogether/features/wishlist/presentation/wishlist_details_page.dart';
import 'package:wishtogether/features/wishlist/presentation/item_form_page.dart';

// The query parameter used for redirects.
const String redirectToParam = 'redirect_to';

class AuthListenable extends ChangeNotifier {
  final AuthSession session;

  AuthListenable(this.session) {
    session.uidChanges.listen(_handleAuthChange);
  }

  /// Owns the auth transition: derives the user reference and reports the
  /// outcome on every change, including sign-out.
  ///
  /// The provider list is read from the session at the moment of the change,
  /// because the uid stream cannot carry it.
  ///
  /// Tolerates a missing [AppLog] because `createRouter` is called by tests
  /// that register only a `UserRepository`.
  void _handleAuthChange(String? uid) {
    try {
      final log = appLogOrNull;
      if (log != null) {
        log.setUserRef(uid);
        final outcome = authOutcomeFor(
          signedIn: uid != null,
          providerIds: session.providerIds,
        );
        if (outcome != null) {
          log.event(AuthStateEvent(outcome: outcome));
        }
      }
    } catch (_) {
      // Diagnostics must never stop the router refreshing.
    }
    notifyListeners();
  }
}

/// Resolves the repository used for profile reads and writes.
///
/// The composition root supplies it once; tests may inject one. This is the
/// only place that may fall back to the locator, so a staging build cannot
/// accidentally construct a production repository.
UserRepository resolveUserRepository([UserRepository? injected]) =>
    injected ?? getIt<UserRepository>();

/// Records one `routeChanged` per visible route pattern change.
///
/// `GoRouter.observers` only sees Navigator push/pop, so `go()`, redirects and
/// deep links would be invisible there. The route-information notifier notifies
/// for `go()`, `push()` and deep links, but not for Navigator/AppBar/system
/// back, which left the session route at the pushed page after leaving it. The
/// router delegate updates its configuration and notifies on every route
/// change, including back navigation and redirect destinations; the
/// last-pattern gate keeps this to one record per pattern change. Two different
/// ids on the same route (`/wishlist/a` → `/wishlist/b`) are one record, by
/// design: the reported value is the pattern.
///
/// The value is the *visible* location: a pushed page reports its own
/// location, a pop reports the page underneath, and a redirect reports the
/// destination the user landed on (a signed-out `/wishlist/abc` records
/// `/login`). Error routes have no matches, so they report the redacted error
/// location instead of reading `router.state`. The provider is only the seed
/// before the router mounts, while the delegate configuration is empty.
class RouteChangeRecorder {
  RouteChangeRecorder._(this._router, this._log, this._lastPattern);

  /// Starts recording; the listener lives with the router.
  static void attach({required GoRouter router, required AppLog log}) {
    final seed =
        _visiblePattern(router) ??
        redactRoute(router.routeInformationProvider.value.uri.toString());
    final recorder = RouteChangeRecorder._(router, log, seed);
    router.routerDelegate.addListener(recorder._onRouteChanged);
  }

  final GoRouter _router;
  final AppLog _log;
  String _lastPattern;

  /// The redacted pattern of the visible page, or null before the delegate has
  /// a configuration. Error routes carry no matches, so they report their own
  /// URI instead of reading `router.state`.
  static String? _visiblePattern(GoRouter router) {
    final configuration = router.routerDelegate.currentConfiguration;
    if (configuration.isError) {
      return redactRoute(configuration.uri.toString());
    }
    if (configuration.isEmpty) {
      return null;
    }
    return redactRoute(router.state.uri.toString());
  }

  void _onRouteChanged() {
    final pattern = _visiblePattern(_router);
    if (pattern == null || pattern == _lastPattern) {
      return;
    }
    _lastPattern = pattern;
    _log.routeChanged(pattern);
  }
}

GoRouter createRouter(
  AuthSession session, {
  UserRepository? userRepository,
  String? initialLocation,
}) {
  // Resolve the repository once at composition time so every redirect uses the
  // same database target as the rest of the app.
  final repository = resolveUserRepository(userRepository);

  final router = GoRouter(
    initialLocation: initialLocation,
    refreshListenable: AuthListenable(session),
    redirect: (BuildContext context, GoRouterState state) =>
        handleRedirect(state.uri.toString(), session, userRepo: repository),
    errorPageBuilder: (BuildContext context, GoRouterState state) =>
        _materialPage(state, RouteErrorPage(error: state.error)),
    // `logRouteLiterals` mirrors these page path constants; the literal test in
    // test/core/logging/route_literals_test.dart fails if one is missing.
    routes: <RouteBase>[
      homePageRoute(),
      loginPageRoute(),
      verificationPageRoute(),
      wishlistFormPageRoute(),
      groupFormPageRoute(),
      profilePageRoute(),
      joinGroupPageRoute(),
    ],
  );

  final log = appLogOrNull;
  if (log != null) {
    RouteChangeRecorder.attach(router: router, log: log);
  }
  return router;
}

Future<String?> handleRedirect(
  String uriString,
  AuthSession session, {
  UserRepository? userRepo,
}) async {
  final uri = Uri.parse(uriString);
  final loggedIn = session.currentUserId != null;
  if (!loggedIn) {
    return _redirectIfNotLoggedIn(uri, uriString);
  }

  // --- User is Logged In ---

  // The profile document has to exist before any route can decide what to show.
  // The login redirect used to return before this, which sent a brand-new
  // account to home with no `users/{uid}` document to render.
  final user = await resolveUserRepository(userRepo).getOrCreateUser(
    session.currentUserId!,
    email: session.currentUserEmail,
    phoneNumber: session.currentUserPhoneNumber,
  );
  final hasDisplayName = user.hasDisplayName;

  if (uri.path == LoginPage.route) {
    return _redirectFromLogin(uri, hasDisplayName);
  }

  if (uri.path == VerificationPage.route) {
    return _redirectFromVerify(uri, hasDisplayName);
  }

  if (!hasDisplayName) {
    return _redirectToProfile(uri, uriString);
  }

  return null; // No redirect needed.
}

/// If not on the login page, redirects to it, preserving the original destination.
String? _redirectIfNotLoggedIn(Uri uri, String originalUri) {
  if (uri.path == LoginPage.route || uri.path == VerificationPage.route) {
    return null;
  }
  return '${LoginPage.route}?$redirectToParam=${Uri.encodeComponent(originalUri)}';
}

/// Redirects a signed-in user away from the login page.
///
/// A user with no display name still needs onboarding first, so they go to the
/// profile page (preserving any `redirect_to`); everyone else goes to the
/// intended destination or home.
String _redirectFromLogin(Uri uri, bool hasDisplayName) {
  final redirectTo = uri.queryParameters[redirectToParam];
  if (!hasDisplayName) {
    return redirectTo == null
        ? ProfilePage.route
        : '${ProfilePage.route}?$redirectToParam=${Uri.encodeComponent(redirectTo)}';
  }
  return redirectTo ?? HomePage.route;
}

/// Redirects away from the verify page to the intended destination or home.
/// If user has no display name, redirects to profile page preserving redirect_to.
String _redirectFromVerify(Uri uri, bool hasDisplayName) {
  if (!hasDisplayName) {
    final redirectTo = uri.queryParameters[redirectToParam] ?? uri.toString();
    return '${ProfilePage.route}?$redirectToParam=${Uri.encodeComponent(redirectTo)}';
  }
  return uri.queryParameters[redirectToParam] ?? HomePage.route;
}

/// If not on the profile page, redirects to it, preserving the redirect destination.
String? _redirectToProfile(Uri uri, String originalUri) {
  if (uri.path == ProfilePage.route) return null;
  final redirectTo = uri.queryParameters[redirectToParam] ?? originalUri;
  return '${ProfilePage.route}?$redirectToParam=${Uri.encodeComponent(redirectTo)}';
}

/// Builds the Flutter Material page for a route.
///
/// go_router 18 chooses its default page by looking for `material_ui`'s
/// `MaterialApp`. This app mounts the Flutter SDK's `MaterialApp.router`, so
/// an automatic page would be a `NoTransitionPage` with no Material
/// transition. Every route states its page here instead; do not migrate the
/// app to `material_ui` to satisfy go_router's check.
Page<void> _materialPage(GoRouterState state, Widget child) {
  return MaterialPage<void>(
    key: state.pageKey,
    name: state.name ?? state.path,
    arguments: <String, String>{
      ...state.pathParameters,
      ...state.uri.queryParameters,
    },
    restorationId: state.pageKey.value,
    child: child,
  );
}

/// A [GoRoute] whose page is always a Flutter SDK [MaterialPage].
///
/// The factory keeps the page-type choice in one place: a route added with a
/// bare `builder` and no `pageBuilder` would fall back to go_router's
/// `material_ui` detection and silently lose its transition.
///
/// The route builder runs inside a [Builder] under the page, matching
/// go_router's own Material page adapter, so an inherited lookup such as
/// `GoRouterState.of(context)` sees the page context.
GoRoute _materialRoute({
  required String path,
  String? name,
  required GoRouterWidgetBuilder builder,
  GoRouterRedirect? redirect,
  ExitCallback? onExit,
  List<RouteBase> routes = const <RouteBase>[],
}) {
  return GoRoute(
    path: path,
    name: name,
    redirect: redirect,
    onExit: onExit,
    routes: routes,
    pageBuilder: (BuildContext context, GoRouterState state) => _materialPage(
      state,
      Builder(builder: (BuildContext context) => builder(context, state)),
    ),
  );
}

GoRoute homePageRoute() => _materialRoute(
  path: HomePage.route,
  builder: (BuildContext context, GoRouterState state) => const HomePage(),
  routes: [wishlistDetailsPageRoute(), groupDetailsPageRoute()],
);

/// A path parameter when it is present and not blank, else null.
///
/// A redirect or builder uses this to fall back instead of dereferencing a
/// missing id. Non-blank ids are returned unchanged.
String? _pathId(GoRouterState state, String name) {
  final id = state.pathParameters[name];
  return id == null || id.trim().isEmpty ? null : id;
}

/// The `:id` of the page a nested route hangs under, or null when the state
/// carries no usable segment.
String? _parentId(GoRouterState state) => _pathId(state, 'id');

GoRoute wishlistDetailsPageRoute() => _materialRoute(
  name: WishlistDetailsPage.routeName,
  path: WishlistDetailsPage.route.substring(1),
  builder: (BuildContext context, GoRouterState state) {
    final wishlistId = state.pathParameters['id']!;
    return WishlistDetailsPage(wishlistId: wishlistId);
  },
  routes: [
    itemFormPageCreateRoute(),
    wishlistFormPageEditRoute(),
    itemFormPageEditRoute(),
  ],
);

GoRoute itemFormPageCreateRoute() => _materialRoute(
  name: ItemFormPage.createRouteName,
  path: ItemFormPage.createRoute,
  // A per-push guard, so a second create form cannot detach the first one's
  // browser-back guard.
  onExit: (BuildContext context, GoRouterState state) {
    final args = routeExtra<CreateItemRouteArgs>(state);
    return args == null ? true : args.leaveGuard.requestLeave();
  },
  // A deep link or reload has no guard to reach; send it back to the list so
  // the draft cannot be silently dropped by an unguarded browser back. Without
  // an id there is no list to return to, so home is the only safe destination.
  redirect: (BuildContext context, GoRouterState state) {
    final wishlistId = _parentId(state);
    if (wishlistId == null) {
      return HomePage.route;
    }
    return routeExtra<CreateItemRouteArgs>(state) == null
        ? '/wishlist/$wishlistId'
        : null;
  },
  // A browser-history restore rebuilds the pushed page with its extra dropped
  // (the history codec cannot encode a leave guard), and that restore can
  // bypass the redirect above. Never build the form without its guard.
  builder: (BuildContext context, GoRouterState state) {
    final args = routeExtra<CreateItemRouteArgs>(state);
    final wishlistId = _parentId(state);
    if (args == null || wishlistId == null) {
      return const RouteUnavailablePage();
    }
    return ItemFormPage(wishlistId: wishlistId, leaveGuard: args.leaveGuard);
  },
);

GoRoute wishlistFormPageEditRoute() => _materialRoute(
  name: WishlistFormPage.editRouteName,
  path: WishlistFormPage.editRoute,
  // The loader reads the wishlist by this path id; without a usable id there
  // is no parent list to return to.
  redirect: (BuildContext context, GoRouterState state) {
    return _parentId(state) == null ? HomePage.route : null;
  },
  // A builder can run even when a redirect was bypassed; fall back instead of
  // passing a missing id.
  builder: (BuildContext context, GoRouterState state) {
    final wishlistId = _parentId(state);
    return wishlistId == null
        ? const EntityNotFoundPage(
            title: WishlistEditPage.notFoundTitle,
            message: WishlistEditPage.notFoundMessage,
          )
        : WishlistEditPage(wishlistId: wishlistId);
  },
);

GoRoute itemFormPageEditRoute() {
  // One guard per route instance: the edit route shares it between onExit and
  // the loaded form, so a browser back after reload or deep link still asks.
  final leaveGuard = ItemFormLeaveGuard();
  return _materialRoute(
    name: ItemFormPage.editRouteName,
    path: ItemFormPage.editRoute,
    // A browser back replaces the route instead of popping it, so it never
    // reaches the form's PopScope; onExit is the hook that can stop it and let
    // the form ask about its unsaved change.
    onExit: (BuildContext context, GoRouterState state) =>
        leaveGuard.requestLeave(),
    // The loader reads the item by these path ids; without a wishlist id there
    // is no list to fall back to, and without an item id the list itself is
    // the fallback.
    redirect: (BuildContext context, GoRouterState state) {
      final wishlistId = _parentId(state);
      if (wishlistId == null) {
        return HomePage.route;
      }
      return _pathId(state, 'itemId') == null ? '/wishlist/$wishlistId' : null;
    },
    // A builder can run even when a redirect was bypassed; never build a form
    // without both ids.
    builder: (BuildContext context, GoRouterState state) {
      final wishlistId = _parentId(state);
      final itemId = _pathId(state, 'itemId');
      if (wishlistId == null || itemId == null) {
        return const EntityNotFoundPage(
          title: ItemEditPage.notFoundTitle,
          message: ItemEditPage.notFoundMessage,
        );
      }
      return ItemEditPage(
        wishlistId: wishlistId,
        itemId: itemId,
        leaveGuard: leaveGuard,
      );
    },
  );
}

GoRoute groupDetailsPageRoute() => _materialRoute(
  name: GroupDetailsPage.routeName,
  path: GroupDetailsPage.route.substring(1),
  builder: (BuildContext context, GoRouterState state) {
    final groupId = state.pathParameters['id']!;
    return GroupDetailsPage(groupId: groupId);
  },
  routes: [groupFormPageEditRoute()],
);

GoRoute groupFormPageEditRoute() => _materialRoute(
  name: GroupFormPage.editRouteName,
  path: GroupFormPage.editRoute,
  // The loader reads the group by this path id; without a usable id there is
  // no parent group to return to.
  redirect: (BuildContext context, GoRouterState state) {
    return _parentId(state) == null ? HomePage.route : null;
  },
  // A builder can run even when a redirect was bypassed; fall back instead of
  // passing a missing id.
  builder: (BuildContext context, GoRouterState state) {
    final groupId = _parentId(state);
    return groupId == null
        ? const EntityNotFoundPage(
            title: GroupEditPage.notFoundTitle,
            message: GroupEditPage.notFoundMessage,
          )
        : GroupEditPage(groupId: groupId);
  },
);

GoRoute loginPageRoute() => _materialRoute(
  path: LoginPage.route,
  builder: (BuildContext context, GoRouterState state) {
    return const LoginPage();
  },
);

GoRoute verificationPageRoute() => _materialRoute(
  path: VerificationPage.route,
  builder: (BuildContext context, GoRouterState state) {
    final verificationId = routeExtra<String>(state);
    if (verificationId == null) {
      return const Scaffold(
        body: Center(child: Text('Invalid verification link.')),
      );
    }
    final redirectTo = state.uri.queryParameters[redirectToParam];
    return VerificationPage(
      verificationId: verificationId,
      redirectTo: redirectTo,
    );
  },
);

GoRoute wishlistFormPageRoute() => _materialRoute(
  path: WishlistFormPage.createRoute,
  builder: (BuildContext context, GoRouterState state) {
    return const WishlistFormPage();
  },
);

GoRoute groupFormPageRoute() => _materialRoute(
  path: GroupFormPage.createRoute,
  builder: (BuildContext context, GoRouterState state) {
    return const GroupFormPage();
  },
);

GoRoute profilePageRoute() => _materialRoute(
  path: ProfilePage.route,
  builder: (BuildContext context, GoRouterState state) {
    final redirectTo = state.uri.queryParameters[redirectToParam];
    return ProfilePage(redirectTo: redirectTo);
  },
);

GoRoute joinGroupPageRoute() => _materialRoute(
  name: JoinGroupPage.routeName,
  path: JoinGroupPage.route,
  builder: (BuildContext context, GoRouterState state) {
    final groupId = state.uri.queryParameters[JoinGroupPage.groupIdParam];
    if (groupId == null) {
      return const Scaffold(
        body: Center(child: Text('Invalid invitation link.')),
      );
    }
    return JoinGroupPage(groupId: groupId);
  },
);

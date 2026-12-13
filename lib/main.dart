import 'package:firebase_app_check/firebase_app_check.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart'
    show
        defaultTargetPlatform,
        kDebugMode,
        kIsWeb,
        kReleaseMode,
        TargetPlatform,
        visibleForTesting;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_web_plugins/url_strategy.dart';
import 'package:go_router/go_router.dart';
import 'package:sentry_flutter/sentry_flutter.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:wishtogether/core/deep_links.dart';
import 'package:wishtogether/core/keyboard_dismissal.dart';
import 'package:wishtogether/core/logging/app_event.dart';
import 'package:wishtogether/core/logging/diagnostics.dart';
import 'package:wishtogether/core/logging/sentry_sink.dart';
import 'package:wishtogether/core/logging/sentry_startup.dart';
import 'package:wishtogether/core/platform_info.dart';
import 'package:wishtogether/core/providers.dart';
import 'package:wishtogether/core/service_locator.dart';
import 'package:wishtogether/features/app_update/application/check_for_update.dart';
import 'package:wishtogether/features/app_update/application/retry_update_gate.dart';
import 'package:wishtogether/features/app_update/data/app_update_service.dart';
import 'package:wishtogether/features/app_update/domain/update_decision.dart';
import 'package:wishtogether/features/app_update/domain/update_url.dart';
import 'package:wishtogether/features/app_update/presentation/update_required_page.dart';
import 'package:wishtogether/features/auth/domain/auth_session.dart';

import 'firebase_options.dart';

import 'core/router.dart';
import 'core/theme.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // Installed before any plugin runs, so a Universal Link queued during startup
  // is kept and web routes are real paths before Sentry sees them.
  usePathUrlStrategy();
  // Captured once, before the update gate can mount its own MaterialApp: the
  // browser route is the cold-start location, and a retry after a blocked gate
  // must still open it.
  _launchLocation = WidgetsBinding.instance.platformDispatcher.defaultRouteName;
  _deepLinks = DeepLinkService();

  await startWithDiagnostics(
    dsn: wtSentryDsn,
    start: () => _startUp(),
    startWithSentry: _startWithSentry,
  );
}

/// Pins the composition root's DSN decision.
///
/// An empty DSN means Sentry is never initialised: no SDK, no native handler,
/// no network. Testing the branch itself — not only the predicate — is what
/// keeps a future refactor from waking the SDK in tests and CI. The DSN is
/// passed to the Sentry runner so the gate and the configured value cannot
/// diverge.
@visibleForTesting
Future<void> startWithDiagnostics({
  required String dsn,
  required Future<void> Function() start,
  required Future<void> Function(String dsn) startWithSentry,
}) async {
  if (!sentryDsnConfigured(dsn)) {
    await start();
    return;
  }
  await startWithSentry(dsn);
}

Future<void> _startWithSentry(String dsn) async {
  final identity = await SentryStartup.readIdentity();
  final startup = SentryStartup.fromEnvironment(
    identity: identity,
    releaseMode: kReleaseMode,
    dsn: dsn,
  );
  var appRunnerStarted = false;
  try {
    await SentryFlutter.init(
      startup.configure,
      appRunner: () async {
        appRunnerStarted = true;
        await _startUp(
          identity: identity,
          sentryTransport: LiveSentryTransport(),
        );
      },
    );
  } catch (error, stackTrace) {
    // A malformed or rotated DSN must not leave the user on a blank screen.
    if (!appRunnerStarted) {
      await _startUp(identity: identity);
    } else {
      // The app runner had already begun; a real startup failure must stay
      // visible instead of turning into a silent blank screen.
      Error.throwWithStackTrace(error, stackTrace);
    }
  }
}

/// The startup without Sentry, plus the diagnostics that are inert without a
/// DSN.
Future<void> _startUp({
  BuildIdentity? identity,
  SentryTransport? sentryTransport,
}) async {
  // Without a Sentry identity already in hand, start the read before Firebase so
  // the iOS package-info call overlaps its init.
  final identityFuture = identity == null
      ? SentryStartup.readIdentity()
      : Future<BuildIdentity>.value(identity);
  await Firebase.initializeApp(options: DefaultFirebaseOptions.currentPlatform);
  final launchIdentity = await identityFuture;

  final diagnostics = createLaunchDiagnostics(
    identity: launchIdentity,
    consoleEnabled: kDebugMode,
    sentryTransport: sentryTransport,
  );
  setupServiceLocator(appLog: diagnostics.log);

  await _activateAppCheck();

  // The update gate runs at startup, after Firebase is ready. It fails open:
  // only an explicit minimum from Remote Config can block the app.
  final updateDecision = await _checkForUpdate();
  if (updateDecision.isBlocked) {
    runApp(
      UpdateRequiredApp(
        message: updateDecision.message,
        onUpdate: _updateLauncher(updateDecision.updateUrl),
        onCheckAgain: _checkForUpdateAgain,
      ),
    );
    return;
  }

  _startApp();
}

/// Runs the gate, treating any unexpected failure as "do not block".
Future<UpdateDecision> _checkForUpdate() =>
    checkForUpdate(() => getIt<AppUpdateService>().check());

bool _appStarted = false;
late final String _launchLocation;
late final DeepLinkService _deepLinks;

void _startApp() {
  if (_appStarted) {
    return;
  }
  startApp(
    links: _deepLinks,
    session: getIt<AuthSession>(),
    mount: runApp,
    platformDefault: _launchLocation,
  );
  _appStarted = true;
}

/// Composition step shared with the startup test: apply the start location to
/// the router, mount the app, then forward warm links.
///
/// [platformDefault] is the route the platform opened on: on web the browser
/// path and query. Production captures it once at launch; tests pass it
/// directly.
@visibleForTesting
void startApp({
  required DeepLinkService links,
  required AuthSession session,
  required void Function(WishTogetherApp app) mount,
  required String platformDefault,
}) {
  final initialLocation = initialLocationFor(
    pendingLocation: links.takePendingLocation(),
    platformDefault: platformDefault,
  );
  final log = appLogOrNull;
  if (log != null) {
    // Seed the session route before anything else is reported, so an event on a
    // deep-link cold start carries the page the user actually opened.
    // routeChanged redacts the location; the event then reports the pattern
    // the session actually holds.
    log.routeChanged(initialLocation);
    log.event(
      SessionStartEvent(
        build: log.session.build,
        platform: log.session.platform,
        route: log.session.route,
      ),
    );
  }

  final router = createRouter(session, initialLocation: initialLocation);
  mount(WishTogetherApp(router: router));
  links.attach((location) => router.go(location));
}

/// Re-runs the gate and, when it is conclusively satisfied, replaces the
/// blocker with the app.
///
/// A retry that merely fails open must not unlock a confirmed block: offline
/// users could otherwise tap through the gate.
Future<bool> _checkForUpdateAgain() {
  return retryUpdateGate(check: _checkForUpdate, start: _startApp);
}

/// Builds the blocking screen's update action, or null when no usable URL is
/// configured (which disables the button).
///
/// Returns whether the store opened, so the screen can show a fallback message
/// when it did not.
Future<bool> Function()? _updateLauncher(String updateUrl) {
  final uri = parseUpdateUrl(updateUrl);
  if (uri == null) {
    return null;
  }
  return () async {
    try {
      final opened = await launchUrl(uri, mode: LaunchMode.externalApplication);
      if (!opened) {
        appLogOrNull?.event(
          const UpdateGateEvent(
            result: UpdateGateResult.blocked,
            reason: 'store-not-opened',
          ),
        );
      }
      return opened;
    } catch (error, stackTrace) {
      appLogOrNull?.error(error, stackTrace, code: 'store-open-failed');
      return false;
    }
  };
}

/// Whether App Check activation applies on this platform.
///
/// App Check is activated only on a native iOS build; web and Android have no
/// App Check provider configured.
@visibleForTesting
bool appCheckAppliesOn({
  required bool isWeb,
  required TargetPlatform platform,
}) => isNativeIos(isWeb: isWeb, platform: platform);

/// Activates App Check on iOS using the DeviceCheck provider.
Future<void> _activateAppCheck() async {
  if (!appCheckAppliesOn(isWeb: kIsWeb, platform: defaultTargetPlatform)) {
    return;
  }
  await FirebaseAppCheck.instance.activate(
    providerApple: const AppleDeviceCheckProvider(),
  );
  appLogOrNull?.event(
    const AppCheckEvent(result: 'activated', provider: 'devicecheck'),
  );
}

class WishTogetherApp extends StatelessWidget {
  final GoRouter router;

  /// Wraps the page area, outside the navigator.
  ///
  /// Production passes nothing. A development entrypoint uses it to frame every
  /// page with the strip that marks the build and names the scenario, so a
  /// screenshot can never be mistaken for the real app.
  ///
  /// The frame is an *ancestor* of the pages, not a sibling: Flutter drops the
  /// semantics of anything painted before a route, so a labelled strip placed
  /// beside the navigator would never reach an accessibility tree.
  final Widget Function(Widget pages)? pageFrame;

  const WishTogetherApp({super.key, required this.router, this.pageFrame});

  @override
  Widget build(BuildContext context) {
    final app = MaterialApp.router(
      routerConfig: router,
      title: 'WishTogether',
      // The DEBUG ribbon is noise in screenshots and demos. It only ever
      // renders in debug builds, so this has no effect on release.
      debugShowCheckedModeBanner: false,
      theme: lightTheme,
      darkTheme: darkTheme,
      themeMode: ThemeMode.system,
      builder: (context, child) {
        final pages = Container(
          color: Theme.of(context).scaffoldBackgroundColor,
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 1000),
              child: child,
            ),
          ),
        );
        final frame = pageFrame;
        final content = frame == null ? pages : frame(pages);
        return KeyboardDismissal(child: content);
      },
    );
    return ProviderScope(retry: disableAutomaticRetry, child: app);
  }
}

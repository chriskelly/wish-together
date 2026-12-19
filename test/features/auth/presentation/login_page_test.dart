import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:mocktail/mocktail.dart';
import 'package:url_launcher_platform_interface/link.dart';
import 'package:url_launcher_platform_interface/url_launcher_platform_interface.dart';
import 'package:wishtogether/common/widgets/brand_hero.dart';
import 'package:wishtogether/core/design_tokens.dart';
import 'package:wishtogether/core/deep_links.dart';
import 'package:wishtogether/core/logging/app_event.dart';
import 'package:wishtogether/core/logging/app_log.dart';
import 'package:wishtogether/core/logging/log_sink.dart';
import 'package:wishtogether/core/router.dart';

import '../../../core/logging/recording_sink.dart';
import '../../../support/focus_node.dart';

import 'package:wishtogether/core/service_locator.dart';
import 'package:wishtogether/features/auth/data/auth_service.dart';
import 'package:wishtogether/features/auth/data/google_auth_error.dart';
import 'package:wishtogether/features/auth/data/phone_verification.dart';
import 'package:wishtogether/features/auth/data/user_repository.dart';
import 'package:wishtogether/features/auth/presentation/login_page.dart';
import 'package:wishtogether/features/auth/presentation/verification_page.dart';
import 'package:wishtogether/main.dart';

class MockAuthService extends Mock implements AuthService {}

class MockUserRepository extends Mock implements UserRepository {}

/// A service mock whose platform is already answered.
MockAuthService mockAuthService({bool isWeb = false}) {
  final authService = MockAuthService();
  when(() => authService.isWeb).thenReturn(isWeb);
  return authService;
}

const String phoneNumber = '4085551234';
const String verificationId = 'native-verification-id';

/// Records the privacy-policy launch instead of opening a browser.
class FakeUrlLauncherPlatform extends UrlLauncherPlatform {
  Uri? launchedUrl;
  PreferredLaunchMode? launchMode;

  @override
  LinkDelegate? get linkDelegate => null;

  @override
  Future<bool> canLaunch(String url) async => true;

  @override
  Future<bool> launchUrl(String url, LaunchOptions options) async {
    launchedUrl = Uri.parse(url);
    launchMode = options.mode;
    return true;
  }
}

/// The two lines the login hero authors, so a wrappable paragraph cannot
/// satisfy the assertion.
const String firstTitleLine = 'Welcome to';
const String secondTitleLine = 'WishTogether';

/// The narrow phone the title has to survive.
const double viewportWidth = 320;

/// The top inset a notched phone reports.
const double statusBarInset = 47;

/// Whether the phone field currently owns the focus.
bool phoneFieldHasFocus(WidgetTester tester) =>
    focusNodeOf(tester, find.byType(TextField)).hasFocus;

void main() {
  group('shouldShowAppleSignInButton', () {
    test('shows on native iOS', () {
      expect(
        shouldShowAppleSignInButton(isWeb: false, platform: TargetPlatform.iOS),
        isTrue,
      );
    });

    test('hides on iOS Safari, where web resolves to the browser OS', () {
      expect(
        shouldShowAppleSignInButton(isWeb: true, platform: TargetPlatform.iOS),
        isFalse,
      );
    });

    test('hides on Android', () {
      expect(
        shouldShowAppleSignInButton(
          isWeb: false,
          platform: TargetPlatform.android,
        ),
        isFalse,
      );
    });

    test('hides on web regardless of the browser OS', () {
      expect(
        shouldShowAppleSignInButton(
          isWeb: true,
          platform: TargetPlatform.android,
        ),
        isFalse,
      );
    });

    test('hides on macOS', () {
      expect(
        shouldShowAppleSignInButton(
          isWeb: false,
          platform: TargetPlatform.macOS,
        ),
        isFalse,
      );
    });
  });

  group('LoginPage support code', () {
    setUp(() async {
      await getIt.reset();
      final authService = mockAuthService();
      getIt.registerSingleton<AuthService>(authService);
      getIt.registerSingleton<AppLog>(
        AppLog(session: testSession, sinks: const []),
      );
    });

    tearDown(getIt.reset);

    testWidgets('shows the support code to a signed-out user', (tester) async {
      await tester.pumpWidget(const MaterialApp(home: LoginPage()));
      await tester.pump();

      expect(find.text(testSession.supportCode), findsOneWidget);
    });
  });

  group('LoginPage privacy policy', () {
    late FakeUrlLauncherPlatform urlLauncher;
    late UrlLauncherPlatform originalLauncher;

    setUp(() async {
      await getIt.reset();
      getIt.registerSingleton<AuthService>(mockAuthService());
      getIt.registerSingleton<AppLog>(
        AppLog(session: testSession, sinks: const []),
      );
      originalLauncher = UrlLauncherPlatform.instance;
      urlLauncher = FakeUrlLauncherPlatform();
      UrlLauncherPlatform.instance = urlLauncher;
    });

    tearDown(() async {
      UrlLauncherPlatform.instance = originalLauncher;
      await getIt.reset();
    });

    testWidgets('opens the canonical URL in the external browser', (
      tester,
    ) async {
      // Arrange
      await tester.pumpWidget(const MaterialApp(home: LoginPage()));
      await tester.pump();
      await tester.ensureVisible(find.text('Privacy Policy'));
      await tester.pump();

      // Act
      await tester.tap(find.text('Privacy Policy'));
      await tester.pump();
      await tester.pump();

      // Assert
      expect(
        urlLauncher.launchedUrl,
        Uri.parse('https://wishtogether.gift/privacy'),
      );
      expect(urlLauncher.launchMode, PreferredLaunchMode.externalApplication);
    });
  });

  group('LoginPage title', () {
    setUp(() async {
      await getIt.reset();
      final authService = mockAuthService();
      getIt.registerSingleton<AuthService>(authService);
      getIt.registerSingleton<AppLog>(
        AppLog(session: testSession, sinks: const []),
      );
    });

    tearDown(getIt.reset);

    testWidgets('scales the longer line down instead of breaking it', (
      tester,
    ) async {
      // Arrange: a 320 px phone at the largest system text scale. The title
      // was one paragraph on a screen this narrow, so it broke mid-word and
      // left a final "r" alone on a third line.
      tester.view.physicalSize = const Size(viewportWidth, 640);
      tester.view.devicePixelRatio = 1.0;
      tester.platformDispatcher.textScaleFactorTestValue = 2.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

      // Act
      await tester.pumpWidget(const MaterialApp(home: LoginPage()));
      await tester.pump();

      // Assert: both authored lines survive as whole lines, and the one that
      // is wider than the block is scaled down rather than wrapped.
      expect(tester.takeException(), isNull);
      expect(find.text(firstTitleLine), findsOneWidget);
      expect(find.text('$firstTitleLine $secondTitleLine'), findsNothing);
      final longerLine = find.text(secondTitleLine);
      expect(longerLine, findsOneWidget);
      final scaled = find.ancestor(
        of: longerLine,
        matching: find.byType(FittedBox),
      );
      expect(scaled, findsOneWidget);
      expect(
        tester.getSize(longerLine).width,
        greaterThan(tester.getSize(scaled).width),
        reason: 'the line has to be wider than its box to need scaling',
      );
      expect(
        tester.getSize(scaled).width,
        // The hero pads its lines by spacingMd on each side.
        lessThanOrEqualTo(viewportWidth - 2 * BrandGeometry.spacingMd),
        reason: 'a scaled line never paints past the block',
      );
    });

    testWidgets('gives the form the room when the keyboard is up', (
      tester,
    ) async {
      // Arrange: a phone in landscape at 2.0 text scale with the keyboard
      // open. A pinned hero taller than the space left would overflow it, and
      // the status bar inset would land on the form if nothing took it over.
      tester.view.physicalSize = const Size(844, 390);
      tester.view.devicePixelRatio = 1.0;
      tester.view.viewInsets = const FakeViewPadding(bottom: 260);
      tester.view.padding = const FakeViewPadding(top: statusBarInset);
      tester.platformDispatcher.textScaleFactorTestValue = 2.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetViewInsets);
      addTearDown(tester.view.resetPadding);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

      // Act
      await tester.pumpWidget(const MaterialApp(home: LoginPage()));
      await tester.pump();

      // Assert
      expect(tester.takeException(), isNull);
      expect(find.byType(BrandHero), findsNothing);
      expect(find.byType(TextField), findsOneWidget);
      expect(
        tester.getTopLeft(find.byType(SingleChildScrollView)).dy,
        greaterThanOrEqualTo(statusBarInset),
        reason: 'the form has to start below the status bar',
      );
    });
  });

  group('LoginPage Google sign-in', () {
    late MockAuthService authService;

    setUp(() async {
      await getIt.reset();
      authService = mockAuthService();
      getIt.registerSingleton<AuthService>(authService);
      getIt.registerSingleton<AppLog>(
        AppLog(session: testSession, sinks: const []),
      );
    });

    tearDown(getIt.reset);

    testWidgets('shows a neutral message when the picker is cancelled', (
      tester,
    ) async {
      // Arrange
      when(() => authService.signInWithGoogle()).thenThrow(
        const GoogleSignInException(code: GoogleSignInExceptionCode.canceled),
      );
      await tester.pumpWidget(const MaterialApp(home: LoginPage()));

      // Act
      await tester.tap(find.text('Sign in with Google'));
      await tester.pump();

      // Assert
      expect(find.text(googleSignInCancelledMessage), findsOneWidget);
      expect(find.textContaining('Google sign-in failed'), findsNothing);
    });

    testWidgets('keeps the failure text for another Google error', (
      tester,
    ) async {
      // Arrange
      when(() => authService.signInWithGoogle()).thenThrow(
        const GoogleSignInException(
          code: GoogleSignInExceptionCode.clientConfigurationError,
          description: 'bad configuration',
        ),
      );
      await tester.pumpWidget(const MaterialApp(home: LoginPage()));

      // Act
      await tester.tap(find.text('Sign in with Google'));
      await tester.pump();

      // Assert
      expect(find.textContaining('Google sign-in failed'), findsOneWidget);
      expect(find.text(googleSignInCancelledMessage), findsNothing);
    });

    testWidgets('shows the existing failure text for a missing ID token', (
      tester,
    ) async {
      // Arrange
      when(() => authService.signInWithGoogle())
          .thenThrow(const GoogleSignInMissingIdTokenException());
      await tester.pumpWidget(const MaterialApp(home: LoginPage()));

      // Act
      await tester.tap(find.text('Sign in with Google'));
      await tester.pump();

      // Assert
      expect(find.textContaining('Google sign-in failed'), findsOneWidget);
      expect(find.text(googleSignInCancelledMessage), findsNothing);
    });

    testWidgets(
      'shows the existing failure text for a native unknown Google failure',
      (tester) async {
        // Arrange
        when(() => authService.signInWithGoogle()).thenThrow(
          const GoogleSignInException(
            code: GoogleSignInExceptionCode.unknownError,
            description: 'native failure',
          ),
        );
        await tester.pumpWidget(const MaterialApp(home: LoginPage()));

        // Act
        await tester.tap(find.text('Sign in with Google'));
        await tester.pump();

        // Assert
        expect(find.textContaining('Google sign-in failed'), findsOneWidget);
        expect(find.text(googleSignInCancelledMessage), findsNothing);
      },
    );
  });

  group('LoginPage web Google setup', () {
    late MockAuthService authService;

    setUp(() async {
      await getIt.reset();
      authService = mockAuthService(isWeb: true);
      getIt.registerSingleton<AuthService>(authService);
      getIt.registerSingleton<AppLog>(
        AppLog(session: testSession, sinks: const []),
      );
    });

    tearDown(getIt.reset);

    testWidgets('starts Google initialization once when the page opens', (
      tester,
    ) async {
      // Arrange: the GIS SDK load stays in flight.
      final prepared = Completer<void>();
      when(() => authService.prepareGoogleSignIn())
          .thenAnswer((_) => prepared.future);

      // Act
      await tester.pumpWidget(const MaterialApp(home: LoginPage()));
      await tester.pump();

      // Assert
      verify(() => authService.prepareGoogleSignIn()).called(1);
      prepared.complete();
      await tester.pump();
    });

    testWidgets('replaces the button when initialization fails', (
      tester,
    ) async {
      // Arrange: the real service rejects its future; it does not throw
      // synchronously from the call.
      when(() => authService.prepareGoogleSignIn()).thenAnswer(
        (_) => Future<void>.error(
          const GoogleSignInException(
            code: GoogleSignInExceptionCode.unknownError,
          ),
        ),
      );

      // Act
      await tester.pumpWidget(const MaterialApp(home: LoginPage()));
      await tester.pump();

      // Assert
      expect(
        find.text(LoginPage.googleSignInUnavailableMessage),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('falls back when initialization never completes', (
      tester,
    ) async {
      // Arrange: a blocked GIS script leaves the prepare future pending.
      final prepared = Completer<void>();
      when(() => authService.prepareGoogleSignIn())
          .thenAnswer((_) => prepared.future);

      // Act
      await tester.pumpWidget(const MaterialApp(home: LoginPage()));
      await tester.pump(LoginPage.googlePrepareTimeout);
      await tester.pump();

      // Assert
      expect(
        find.text(LoginPage.googleSignInUnavailableMessage),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('a disposed page ignores a late initialization failure', (
      tester,
    ) async {
      // Arrange
      final prepared = Completer<void>();
      when(() => authService.prepareGoogleSignIn())
          .thenAnswer((_) => prepared.future);
      await tester.pumpWidget(const MaterialApp(home: LoginPage()));
      await tester.pump();

      // Act: leave the page, then fail the in-flight prepare.
      await tester.pumpWidget(const MaterialApp(home: SizedBox.shrink()));
      prepared.completeError(
        const GoogleSignInException(
          code: GoogleSignInExceptionCode.unknownError,
        ),
      );
      await tester.pump();

      // Assert
      expect(tester.takeException(), isNull);
    });

    testWidgets('native pages never initialize Google', (tester) async {
      // Arrange: the page is native even though this group registered web.
      when(() => authService.isWeb).thenReturn(false);

      // Act
      await tester.pumpWidget(const MaterialApp(home: LoginPage()));
      await tester.pump();

      // Assert
      verifyNever(() => authService.prepareGoogleSignIn());
      expect(find.text('Sign in with Google'), findsOneWidget);
    });
  });

  group('LoginPage validates the number', () {
    late MockAuthService authService;

    setUp(() async {
      await getIt.reset();
      authService = mockAuthService();
      getIt.registerSingleton<AuthService>(authService);
      getIt.registerSingleton<AppLog>(
        AppLog(session: testSession, sinks: const []),
      );
    });

    tearDown(getIt.reset);

    /// A valid request reaches the service and fails there, so a test can
    /// assert what was sent without navigating to the code page.
    void stubFailingRequest() {
      when(() => authService.startPhoneVerification(any()))
          .thenThrow(FirebaseAuthException(code: 'too-many-requests'));
    }

    Future<void> pumpLogin(WidgetTester tester) async {
      final router = GoRouter(
        initialLocation: LoginPage.route,
        routes: [loginPageRoute()],
      );
      await tester.pumpWidget(MaterialApp.router(routerConfig: router));
      await tester.pump();
    }

    testWidgets('rejects an empty field without calling the service', (
      tester,
    ) async {
      // Arrange
      await pumpLogin(tester);

      // Act
      await tester.tap(find.text('Send Verification Code'));
      await tester.pump();

      // Assert
      verifyNever(() => authService.startPhoneVerification(any()));
      expect(find.text(LoginPage.invalidPhoneNumberMessage), findsOneWidget);
    });

    testWidgets('rejects a country code without calling the service', (
      tester,
    ) async {
      // Arrange
      await pumpLogin(tester);
      await tester.enterText(find.byType(TextField), '+14085551234');

      // Act
      await tester.tap(find.text('Send Verification Code'));
      await tester.pump();

      // Assert
      verifyNever(() => authService.startPhoneVerification(any()));
      expect(find.text(LoginPage.invalidPhoneNumberMessage), findsOneWidget);
    });

    testWidgets('rejects an eleven-digit number without calling the service', (
      tester,
    ) async {
      // Arrange
      await pumpLogin(tester);
      await tester.enterText(find.byType(TextField), '14085551234');

      // Act
      await tester.tap(find.text('Send Verification Code'));
      await tester.pump();

      // Assert
      verifyNever(() => authService.startPhoneVerification(any()));
      expect(find.text(LoginPage.invalidPhoneNumberMessage), findsOneWidget);
    });

    testWidgets('sends a formatted number as US E.164', (tester) async {
      // Arrange
      stubFailingRequest();
      await pumpLogin(tester);
      await tester.enterText(find.byType(TextField), '(408) 555-1234');

      // Act
      await tester.tap(find.text('Send Verification Code'));
      await tester.pump();

      // Assert
      verify(() => authService.startPhoneVerification('+14085551234'))
          .called(1);
    });
  });

  group('LoginPage requests one code at a time', () {
    late MockAuthService authService;

    setUp(() async {
      await getIt.reset();
      authService = mockAuthService();
      getIt.registerSingleton<AuthService>(authService);
      getIt.registerSingleton<AppLog>(
        AppLog(session: testSession, sinks: const []),
      );
    });

    tearDown(getIt.reset);

    Future<void> pumpLogin(WidgetTester tester) async {
      final router = GoRouter(
        initialLocation: LoginPage.route,
        routes: [loginPageRoute()],
      );
      await tester.pumpWidget(MaterialApp.router(routerConfig: router));
      await tester.pump();
      await tester.enterText(find.byType(TextField), phoneNumber);
    }

    testWidgets('ignores a second tap before the platform reports', (
      tester,
    ) async {
      // Arrange: the request is in flight; no code has been sent yet.
      final inFlight = Completer<void>();
      when(() => authService.startPhoneVerification(any()))
          .thenAnswer((_) async {
            await inFlight.future;
            return const PhoneVerificationCodeSent(verificationId);
          });
      await pumpLogin(tester);

      // Act
      await tester.tap(find.text('Send Verification Code'));
      await tester.pump();
      await tester.tap(find.text('Send Verification Code'));
      await tester.pump();

      // Assert
      verify(() => authService.startPhoneVerification(any())).called(1);
    });

    testWidgets('re-enables Send after a failure', (tester) async {
      // Arrange
      when(() => authService.startPhoneVerification(any()))
          .thenThrow(FirebaseAuthException(code: 'too-many-requests'));
      await pumpLogin(tester);

      // Act
      await tester.tap(find.text('Send Verification Code'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.text('Send Verification Code'));
      await tester.pump();

      // Assert
      verify(() => authService.startPhoneVerification(any())).called(2);
    });

    testWidgets('tells the user when the platform never reports', (
      tester,
    ) async {
      // Arrange
      when(() => authService.startPhoneVerification(any()))
          .thenThrow(TimeoutException('the platform never reported'));
      await pumpLogin(tester);

      // Act
      await tester.tap(find.text('Send Verification Code'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      // Assert
      expect(find.text(LoginPage.timeoutMessage), findsOneWidget);
    });
  });

  group('LoginPage opens the verification page', () {
    late MockAuthService authService;
    late MockUserRepository userRepository;
    late RecordingSink sink;

    setUp(() async {
      await getIt.reset();
      authService = mockAuthService();
      userRepository = MockUserRepository();
      sink = RecordingSink();
      when(() => authService.currentUserId).thenReturn(null);
      when(() => authService.uidChanges)
          .thenAnswer((_) => const Stream<String?>.empty());
      getIt.registerSingleton<AuthService>(authService);
      getIt.registerSingleton<UserRepository>(userRepository);
      getIt.registerSingleton<AppLog>(
        AppLog(session: testSession, sinks: <LogSink>[sink]),
      );
    });

    tearDown(getIt.reset);

    /// Enters [phoneNumber] on login and sends a code, leaving the verification
    /// page on screen with its push transition finished.
    Future<void> openVerificationPage(WidgetTester tester) async {
      when(() => authService.startPhoneVerification(any())).thenAnswer(
        (_) async => const PhoneVerificationCodeSent(verificationId),
      );
      final router = createRouter(
        authService,
        userRepository: userRepository,
        initialLocation: LoginPage.route,
      );
      await tester.pumpWidget(MaterialApp.router(routerConfig: router));
      await tester.pump();
      await tester.enterText(find.byType(TextField), phoneNumber);
      await tester.tap(find.text('Send Verification Code'));
      // Login's scroll indicator animates on a repeating controller, so
      // `pumpAndSettle` would never return; advance past the push transition.
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
    }

    testWidgets('on top of login, with a back action', (tester) async {
      // Act
      await openVerificationPage(tester);

      // Assert
      expect(find.byType(VerificationPage), findsOneWidget);
      expect(find.byType(BackButton), findsOneWidget);
    });

    testWidgets('returns to login with the number still entered', (
      tester,
    ) async {
      // Arrange
      await openVerificationPage(tester);

      // Act
      await tester.tap(find.byType(BackButton));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      // The popped route is removed from the tree on the frame after its
      // transition finishes.
      await tester.pump();

      // Assert
      expect(find.byType(LoginPage), findsOneWidget);
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller?.text,
        phoneNumber,
      );
      // Leaving through the router must discard the pending sign-in, not only
      // dispose of the page: a browser-back is a different path from a rebuild.
      verify(() => authService.discardPendingPhoneSignIn()).called(1);
    });

    testWidgets(
      'tags login auth events with /login after AppBar back from verify',
      (tester) async {
        // Arrange
        await openVerificationPage(tester);
        expect(
          sink.eventsOf<RouteChangedEvent>().map((event) => event.route),
          <String>[VerificationPage.route],
        );

        // Act
        await tester.tap(find.byType(BackButton));
        await tester.pump();
        await tester.pump(const Duration(seconds: 1));
        await tester.pump();
        getIt<AppLog>().event(
          const AuthStateEvent(
            outcome: AuthOutcome.google,
            code: googleMissingIdTokenCode,
          ),
        );

        // Assert
        expect(
          sink.eventsOf<RouteChangedEvent>().map((event) => event.route),
          <String>[VerificationPage.route, LoginPage.route],
        );
        expect(sink.records.last.toMap()['route'], LoginPage.route);
        expect(sink.records.last.session.route, LoginPage.route);
      },
    );

    testWidgets(
      'tags login auth events with /login after system back from verify',
      (tester) async {
        // Arrange
        await openVerificationPage(tester);
        expect(find.byType(VerificationPage), findsOneWidget);

        // Act
        await tester.binding.handlePopRoute();
        await tester.pump();
        await tester.pump(const Duration(seconds: 1));
        await tester.pump();
        getIt<AppLog>().event(
          const AuthStateEvent(
            outcome: AuthOutcome.google,
            code: googleMissingIdTokenCode,
          ),
        );

        // Assert
        expect(
          sink.eventsOf<RouteChangedEvent>().map((event) => event.route),
          <String>[VerificationPage.route, LoginPage.route],
        );
        expect(sink.records.last.toMap()['route'], LoginPage.route);
        expect(sink.records.last.session.route, LoginPage.route);
      },
    );

    testWidgets(
      'records the opened deep link then visible login after a signed-out startup redirect',
      (tester) async {
        // Arrange: production startup seeds the opened deep link before the
        // router resolves its signed-out redirect to login.
        WishTogetherApp? mounted;
        startApp(
          links: DeepLinkService(links: const Stream<Uri>.empty()),
          session: authService,
          mount: (app) => mounted = app,
          platformDefault: '/wishlist/abc123',
        );

        // Act
        await tester.pumpWidget(mounted!);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));
        getIt<AppLog>().event(
          const AuthStateEvent(
            outcome: AuthOutcome.google,
            code: googleMissingIdTokenCode,
          ),
        );

        // Assert: the startup seed names the opened deep link, then the
        // recorder follows the visible redirect destination.
        expect(
          sink.eventsOf<RouteChangedEvent>().map((event) => event.route),
          <String>['/wishlist/:id', LoginPage.route],
        );
        expect(
          sink.eventsOf<SessionStartEvent>().single.route,
          '/wishlist/:id',
        );
        expect(sink.records.last.toMap()['route'], LoginPage.route);
        expect(sink.records.last.session.route, LoginPage.route);
        final wired = sink.records
            .map((record) => record.toMap().values.join(' '))
            .join(' ');
        expect(wired, isNot(contains('abc123')));
      },
    );
  });

  group('LoginPage keyboard dismissal', () {
    late MockAuthService authService;

    setUp(() async {
      await getIt.reset();
      authService = mockAuthService();
      getIt.registerSingleton<AuthService>(authService);
      getIt.registerSingleton<AppLog>(
        AppLog(session: testSession, sinks: const []),
      );
    });

    tearDown(getIt.reset);

    Future<void> pumpLogin(WidgetTester tester) async {
      final router = GoRouter(
        initialLocation: LoginPage.route,
        routes: [loginPageRoute()],
      );
      await tester.pumpWidget(WishTogetherApp(router: router));
      await tester.pump();
    }

    testWidgets('a downward swipe drops focus and hides the keyboard', (
      tester,
    ) async {
      // Arrange: the on-screen keyboard is up.
      tester.view.viewInsets = const FakeViewPadding(bottom: 300);
      addTearDown(tester.view.resetViewInsets);
      await pumpLogin(tester);
      await tester.showKeyboard(find.byType(TextField));
      await tester.pump();
      expect(phoneFieldHasFocus(tester), isTrue);

      // Act
      await tester.drag(find.text('OR'), const Offset(0, 120));
      await tester.pump();

      // Assert
      expect(phoneFieldHasFocus(tester), isFalse);
      expect(tester.testTextInput.isVisible, isFalse);
    });

    testWidgets('a tap leaves focus and the keyboard alone', (tester) async {
      // Arrange
      tester.view.viewInsets = const FakeViewPadding(bottom: 300);
      addTearDown(tester.view.resetViewInsets);
      await pumpLogin(tester);
      await tester.showKeyboard(find.byType(TextField));
      await tester.pump();

      // Act
      await tester.tap(find.text('OR'));
      await tester.pump();

      // Assert
      expect(phoneFieldHasFocus(tester), isTrue);
      expect(tester.testTextInput.isVisible, isTrue);
    });
  });
}

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:mocktail/mocktail.dart';
import 'package:wishtogether/core/entity_edit_page.dart';
import 'package:wishtogether/core/logging/app_event.dart';
import 'package:wishtogether/core/logging/app_log.dart';
import 'package:wishtogether/core/logging/log_sink.dart';
import 'package:wishtogether/core/logging/session_context.dart';
import 'package:wishtogether/core/providers.dart';
import 'package:wishtogether/core/router.dart';
import 'package:wishtogether/core/route_state.dart';
import 'package:wishtogether/core/service_locator.dart';
import 'package:wishtogether/features/auth/domain/auth_session.dart';
import 'package:wishtogether/features/auth/data/user_repository.dart';
import 'package:wishtogether/features/auth/domain/user.dart';
import 'package:wishtogether/features/auth/presentation/home_page.dart';
import 'package:wishtogether/features/auth/presentation/login_page.dart';
import 'package:wishtogether/features/auth/presentation/profile_page.dart';
import 'package:wishtogether/features/auth/presentation/verification_page.dart';
import 'package:wishtogether/features/group/application/create_group_use_case.dart';
import 'package:wishtogether/features/group/application/update_group_use_case.dart';
import 'package:wishtogether/features/group/data/group_repository.dart';
import 'package:wishtogether/features/group/domain/group.dart';
import 'package:wishtogether/features/group/presentation/group_form_page.dart';
import 'package:wishtogether/features/group/presentation/join_group_page.dart';
import 'package:wishtogether/features/wishlist/application/create_item_use_case.dart';
import 'package:wishtogether/features/wishlist/application/create_wishlist_use_case.dart';
import 'package:wishtogether/features/wishlist/application/reset_claims_use_case.dart';
import 'package:wishtogether/features/wishlist/application/update_item_use_case.dart';
import 'package:wishtogether/features/wishlist/application/update_wishlist_use_case.dart';
import 'package:wishtogether/features/wishlist/data/item_repository.dart';
import 'package:wishtogether/features/wishlist/data/wishlist_repository.dart';
import 'package:wishtogether/features/wishlist/domain/item.dart';
import 'package:wishtogether/features/wishlist/domain/wishlist.dart';
import 'package:wishtogether/features/wishlist/presentation/item_form_page.dart';
import 'package:wishtogether/features/wishlist/presentation/wishlist_details_page.dart';
import 'package:wishtogether/features/wishlist/presentation/wishlist_form_page.dart';

import 'logging/recording_sink.dart';
import '../support/router_state.dart';

class MockAuthSession extends Mock implements AuthSession {}

class MockUserRepository extends Mock implements UserRepository {}

class MockWishlistRepository extends Mock implements WishlistRepository {}

class MockGroupRepository extends Mock implements GroupRepository {}

class MockItemRepository extends Mock implements ItemRepository {}

class MockCreateWishlistUseCase extends Mock implements CreateWishlistUseCase {}

class MockUpdateWishlistUseCase extends Mock implements UpdateWishlistUseCase {}

class MockCreateGroupUseCase extends Mock implements CreateGroupUseCase {}

class MockUpdateGroupUseCase extends Mock implements UpdateGroupUseCase {}

class MockCreateItemUseCase extends Mock implements CreateItemUseCase {}

class MockUpdateItemUseCase extends Mock implements UpdateItemUseCase {}

class MockResetClaimsUseCase extends Mock implements ResetClaimsUseCase {}

const joinPath = '/join?group=123';

/// The widget a route page builds, for tests that inspect page content without
/// mounting it. The context is the test's, not the page's, so this cannot
/// verify an inherited lookup such as `GoRouterState.of(context)`.
Widget pageChild(GoRoute route, BuildContext context, GoRouterState state) {
  final page = route.pageBuilder!(context, state) as MaterialPage<void>;
  final child = page.child;
  return child is Builder ? child.builder(context) : child;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late MockAuthSession mockSession;
  late MockUserRepository mockUserRepository;

  setUp(() {
    mockSession = MockAuthSession();
    mockUserRepository = MockUserRepository();
  });

  group('handleRedirect', () {
    group('user not logged in', () {
      setUp(() {
        when(() => mockSession.currentUserId).thenReturn(null);
      });

      test('should not redirect when on the login page', () async {
        final result = await handleRedirect(
          LoginPage.route,
          mockSession,
          userRepo: mockUserRepository,
        );
        expect(result, isNull);
      });

      test('should not redirect when on the verify page', () async {
        final result = await handleRedirect(
          VerificationPage.route,
          mockSession,
          userRepo: mockUserRepository,
        );
        expect(result, isNull);
      });

      test('should redirect to login page from a protected page with redirect', () async {
        const initialRoute = HomePage.route; // This is '/'
        final result = await handleRedirect(
          initialRoute,
          mockSession,
          userRepo: mockUserRepository,
        );
        final expectedRedirect =
            '${LoginPage.route}?$redirectToParam=${Uri.encodeComponent(initialRoute)}';
        expect(result, expectedRedirect);
      });

      test('should redirect to login page preserving the join link as redirect_to', () async {
        final result = await handleRedirect(
          joinPath,
          mockSession,
          userRepo: mockUserRepository,
        );
        final expectedRedirect =
            '${LoginPage.route}?$redirectToParam=${Uri.encodeComponent(joinPath)}';
        expect(result, expectedRedirect);
      });
    });

    group('user logged in', () {
      setUp(() {
        when(() => mockSession.currentUserId).thenReturn('test-uid');
        when(() => mockSession.currentUserEmail).thenReturn(null);
        when(() => mockSession.currentUserPhoneNumber).thenReturn(null);
      });

      group('user has no display name', () {
        setUp(() {
          when(
            () => mockUserRepository.getOrCreateUser(
              any(),
              email: any(named: 'email'),
              phoneNumber: any(named: 'phoneNumber'),
            ),
          ).thenAnswer((_) async => User(id: 'test-uid'));
        });

        test('should not redirect when on the profile page', () async {
          final result = await handleRedirect(
            ProfilePage.route,
            mockSession,
            userRepo: mockUserRepository,
          );
          expect(result, isNull);
        });

        test('should redirect to profile page from a protected page', () async {
          const initialRoute = HomePage.route; // This is '/'
          final result = await handleRedirect(
            initialRoute,
            mockSession,
            userRepo: mockUserRepository,
          );
          final expectedRedirect =
              '${ProfilePage.route}?$redirectToParam=${Uri.encodeComponent(initialRoute)}';
          expect(result, expectedRedirect);
        });

        test('should redirect to the profile page when signing in from the login page', () async {
          // A brand-new account signs in on /login; home has no user document
          // to render, so it must reach onboarding instead.
          final result = await handleRedirect(
            LoginPage.route,
            mockSession,
            userRepo: mockUserRepository,
          );
          expect(result, ProfilePage.route);
        });

        test('should send a new account to the profile page, preserving redirect_to', () async {
          final loginUriWithRedirect =
              '${LoginPage.route}?$redirectToParam=${Uri.encodeComponent(joinPath)}';
          final result = await handleRedirect(
            loginUriWithRedirect,
            mockSession,
            userRepo: mockUserRepository,
          );
          final expectedRedirect =
              '${ProfilePage.route}?$redirectToParam=${Uri.encodeComponent(joinPath)}';
          expect(result, expectedRedirect);
        });

        test('should redirect to profile page preserving the join link as redirect_to', () async {
          final result = await handleRedirect(
            joinPath,
            mockSession,
            userRepo: mockUserRepository,
          );
          final expectedRedirect =
              '${ProfilePage.route}?$redirectToParam=${Uri.encodeComponent(joinPath)}';
          expect(result, expectedRedirect);
        });

        test('should redirect to profile page preserving redirect_to from verify page', () async {
          final verifyUriWithRedirect =
              '${VerificationPage.route}?$redirectToParam=${Uri.encodeComponent(joinPath)}';
          final result = await handleRedirect(
            verifyUriWithRedirect,
            mockSession,
            userRepo: mockUserRepository,
          );
          final expectedRedirect =
              '${ProfilePage.route}?$redirectToParam=${Uri.encodeComponent(joinPath)}';
          expect(result, expectedRedirect);
        });
      });

      group('user has only a whitespace display name', () {
        setUp(() {
          when(
            () => mockUserRepository.getOrCreateUser(
              any(),
              email: any(named: 'email'),
              phoneNumber: any(named: 'phoneNumber'),
            ),
          ).thenAnswer((_) async => User(id: 'test-uid', displayName: '   '));
        });

        test('should redirect to profile page from a protected page', () async {
          const initialRoute = HomePage.route;

          final result = await handleRedirect(
            initialRoute,
            mockSession,
            userRepo: mockUserRepository,
          );

          final expectedRedirect =
              '${ProfilePage.route}?$redirectToParam=${Uri.encodeComponent(initialRoute)}';
          expect(result, expectedRedirect);
        });
      });

      group('user has a display name', () {
        setUp(() {
          when(
            () => mockUserRepository.getOrCreateUser(
              any(),
              email: any(named: 'email'),
              phoneNumber: any(named: 'phoneNumber'),
            ),
          ).thenAnswer(
            (_) async => User(
              id: 'test-uid',
              email: 'test@test.com',
              displayName: 'Test User',
            ),
          );
        });

        test(
          'should redirect to home page when on login page without redirect',
          () async {
            final result = await handleRedirect(
              LoginPage.route,
              mockSession,
              userRepo: mockUserRepository,
            );
            expect(result, HomePage.route);
          },
        );

        test('should redirect to join link after login', () async {
          final loginUriWithRedirect =
              '${LoginPage.route}?$redirectToParam=${Uri.encodeComponent(joinPath)}';
          final result = await handleRedirect(
            loginUriWithRedirect,
            mockSession,
            userRepo: mockUserRepository,
          );
          expect(result, joinPath);
        });

        test('should redirect to join link after verification', () async {
          final verifyUriWithRedirect =
              '${VerificationPage.route}?$redirectToParam=${Uri.encodeComponent(joinPath)}';
          final result = await handleRedirect(
            verifyUriWithRedirect,
            mockSession,
            userRepo: mockUserRepository,
          );
          expect(result, joinPath);
        });

        test(
          'should not redirect from any other page (including join link)',
          () async {
            // From home
            var result = await handleRedirect(
              HomePage.route,
              mockSession,
              userRepo: mockUserRepository,
            );
            expect(result, isNull);

            // From join link
            result = await handleRedirect(
              '/join?group=123',
              mockSession,
              userRepo: mockUserRepository,
            );
            expect(result, isNull);
          },
        );
      });
    });
  });

  group('handleRedirect repository resolution', () {
    test('uses the registered UserRepository when none is passed', () async {
      when(() => mockSession.currentUserId).thenReturn('test-uid');
      when(() => mockSession.currentUserEmail).thenReturn(null);
      when(() => mockSession.currentUserPhoneNumber).thenReturn(null);
      when(
        () => mockUserRepository.getOrCreateUser(
          any(),
          email: any(named: 'email'),
          phoneNumber: any(named: 'phoneNumber'),
        ),
      ).thenAnswer((_) async => User(id: 'test-uid', displayName: 'Sasha'));
      getIt.registerSingleton<UserRepository>(mockUserRepository);
      addTearDown(getIt.reset);

      final result = await handleRedirect(HomePage.route, mockSession);

      expect(result, isNull);
      verify(
        () => mockUserRepository.getOrCreateUser(
          'test-uid',
          email: null,
          phoneNumber: null,
        ),
      ).called(1);
    });
  });

  group('resolveUserRepository', () {
    test('uses the injected repository', () {
      final injected = MockUserRepository();

      expect(resolveUserRepository(injected), same(injected));
    });

    test('falls back to the registered repository', () {
      getIt.registerSingleton<UserRepository>(mockUserRepository);
      addTearDown(getIt.reset);

      expect(resolveUserRepository(), same(mockUserRepository));
    });
  });

  group('deep-link startup', () {
    test('createRouter starts at the supplied initial location', () {
      when(() => mockSession.uidChanges)
          .thenAnswer((_) => const Stream<String?>.empty());

      const initialLocation = '/join?group=123';
      final router = createRouter(
        mockSession,
        userRepository: mockUserRepository,
        initialLocation: initialLocation,
      );
      addTearDown(router.dispose);

      expect(
        router.routeInformationProvider.value.uri.toString(),
        initialLocation,
      );
    });

    test('forwards a full URL as an opaque location', () async {
      when(() => mockSession.currentUserId).thenReturn(null);

      const hashLogin = 'https://wishtogether.gift/#/login';
      final result = await handleRedirect(
        hashLogin,
        mockSession,
        userRepo: mockUserRepository,
      );

      expect(
        result,
        '${LoginPage.route}?$redirectToParam=${Uri.encodeComponent(hashLogin)}',
      );
    });
  });

  group('route diagnostics', () {
    late RecordingSink sink;

    setUp(() async {
      await getIt.reset();
      sink = RecordingSink();
      getIt.registerSingleton<AppLog>(
        AppLog(session: testSession, sinks: <LogSink>[sink]),
      );
    });

    tearDown(getIt.reset);

    List<String> patterns() =>
        sink.eventsOf<RouteChangedEvent>().map((event) => event.route).toList();

    GoRouter buildRecordingRouter({
      String? initialLocation,
      String? redirectWishlistTo,
    }) {
      final router = GoRouter(
        initialLocation: initialLocation ?? HomePage.route,
        redirect: (context, state) =>
            redirectWishlistTo != null &&
                state.uri.path.startsWith('/wishlist/')
            ? redirectWishlistTo
            : null,
        routes: <RouteBase>[
          GoRoute(
            path: HomePage.route,
            builder: (_, _) => const Scaffold(body: Text('home')),
          ),
          GoRoute(
            path: LoginPage.route,
            builder: (_, _) => const Scaffold(body: Text('login')),
          ),
          GoRoute(
            path: JoinGroupPage.route,
            builder: (_, _) => const Scaffold(body: Text('join')),
          ),
          GoRoute(
            path: WishlistDetailsPage.route,
            builder: (_, _) => const Scaffold(body: Text('wishlist')),
          ),
        ],
      );
      RouteChangeRecorder.attach(router: router, log: getIt<AppLog>());
      addTearDown(router.dispose);
      return router;
    }

    Future<void> pumpRouter(WidgetTester tester, GoRouter router) async {
      await tester.pumpWidget(MaterialApp.router(routerConfig: router));
      await tester.pumpAndSettle();
    }

    testWidgets('records a go() location as a route pattern', (tester) async {
      final router = buildRecordingRouter();
      await pumpRouter(tester, router);

      router.go('/wishlist/abc123?tab=1');
      await tester.pumpAndSettle();

      expect(patterns(), contains('/wishlist/:id'));
    });

    testWidgets('records one entry for two ids on the same route', (
      tester,
    ) async {
      final router = buildRecordingRouter();
      await pumpRouter(tester, router);

      router.go('/wishlist/first');
      await tester.pumpAndSettle();
      router.go('/wishlist/second');
      await tester.pumpAndSettle();

      expect(
        patterns().where((pattern) => pattern == '/wishlist/:id'),
        hasLength(1),
      );
    });

    testWidgets('does not record the initial location twice', (tester) async {
      final router = buildRecordingRouter(initialLocation: '/join?group=123');
      await pumpRouter(tester, router);

      expect(patterns(), isEmpty);
    });

    testWidgets('never records a document id', (tester) async {
      final router = buildRecordingRouter();
      await pumpRouter(tester, router);

      router.go('/wishlist/abc123');
      await tester.pumpAndSettle();

      expect(patterns().join(' '), isNot(contains('abc123')));
    });

    testWidgets('records the visible destination after a redirect', (
      tester,
    ) async {
      final router = buildRecordingRouter(
        redirectWishlistTo: '/login?redirect_to=%2Fwishlist%2Fabc123',
      );
      await pumpRouter(tester, router);

      router.go('/wishlist/abc123');
      await tester.pumpAndSettle();

      expect(patterns(), <String>['/login']);
      expect(patterns().join(' '), isNot(contains('abc123')));
    });

    testWidgets(
      'records a redacted error route for an unknown location without throwing',
      (tester) async {
        final router = buildRecordingRouter();
        await pumpRouter(tester, router);

        router.go('/missing/abc123');
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(patterns(), <String>['/:id/:id']);
        expect(patterns().join(' '), isNot(contains('abc123')));
        expect(patterns().join(' '), isNot(contains('missing')));
      },
    );

    testWidgets(
      'records a redacted error route after redirecting to an unknown location',
      (tester) async {
        final router = buildRecordingRouter(
          redirectWishlistTo: '/missing/abc123',
        );
        await pumpRouter(tester, router);

        router.go('/wishlist/abc123');
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(patterns(), <String>['/:id/:id']);
        expect(patterns().join(' '), isNot(contains('abc123')));
        expect(patterns().join(' '), isNot(contains('missing')));
        expect(patterns().join(' '), isNot(contains('wishlist')));
      },
    );

    testWidgets(
      'attaches without throwing or double-recording an error initial location',
      (tester) async {
        final router = buildRecordingRouter(initialLocation: '/missing/abc123');
        await pumpRouter(tester, router);

        expect(tester.takeException(), isNull);
        expect(patterns(), isEmpty);
      },
    );
  });

  group('auth diagnostics', () {
    late RecordingSink sink;
    late StreamController<String?> authChanges;

    setUp(() async {
      await getIt.reset();
      sink = RecordingSink();
      authChanges = StreamController<String?>();
      addTearDown(authChanges.close);
      getIt.registerSingleton<AppLog>(
        AppLog(session: testSession, sinks: <LogSink>[sink]),
      );
      when(() => mockSession.uidChanges).thenAnswer((_) => authChanges.stream);
      when(() => mockSession.providerIds).thenReturn(const <String>[]);
    });

    tearDown(getIt.reset);

    List<AuthStateEvent> authEvents() =>
        sink.eventsOf<AuthStateEvent>().toList();

    GoRouter buildRouter() {
      final router = createRouter(
        mockSession,
        userRepository: mockUserRepository,
      );
      addTearDown(router.dispose);
      return router;
    }

    test(
      'reports the signed-in provider and stores only the derived ref',
      () async {
        const uid = 'firebase-uid-1';
        when(() => mockSession.providerIds).thenReturn(const <String>['phone']);
        buildRouter();

        authChanges.add(uid);
        await pumpEventQueue();

        expect(authEvents().single.outcome, AuthOutcome.phone);
        final record = sink.records.last;
        expect(record.session.userRef, userRefForUid(uid));
        expect(
          record.toMap().values.join(' '),
          isNot(contains(uid)),
          reason: 'a raw uid must never reach a record',
        );
      },
    );

    test(
      'reports each transition with the provider of that transition',
      () async {
        buildRouter();
        when(() => mockSession.providerIds).thenReturn(const <String>['phone']);

        authChanges.add('uid-phone');
        await pumpEventQueue();

        when(() => mockSession.providerIds)
            .thenReturn(const <String>['apple.com']);
        authChanges.add('uid-apple');
        await pumpEventQueue();

        expect(
          authEvents().map((event) => event.outcome).toList(),
          <AuthOutcome>[AuthOutcome.phone, AuthOutcome.apple],
        );
      },
    );

    test('reports a sign-out transition', () async {
      buildRouter();

      authChanges.add(null);
      await pumpEventQueue();

      expect(authEvents().single.outcome, AuthOutcome.signedOut);
      expect(sink.records.last.session.userRef, isNull);
    });
  });

  group('onExit pop', () {
    testWidgets('an async redirect does not resurrect a popped route', (
      tester,
    ) async {
      final router = GoRouter(
        initialLocation: '/detail',
        redirect: (context, state) async {
          await Future<void>.delayed(Duration.zero);
          return null;
        },
        routes: [
          GoRoute(
            path: '/',
            builder: (context, state) => const Scaffold(body: Text('home')),
            routes: [
              GoRoute(
                path: 'detail',
                onExit: (context, state) => true,
                builder: (context, state) =>
                    const Scaffold(body: Text('detail')),
              ),
            ],
          ),
        ],
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(MaterialApp.router(routerConfig: router));
      await tester.pumpAndSettle();
      expect(find.text('detail'), findsOneWidget);

      router.pop();
      await tester.pumpAndSettle();

      expect(find.text('detail'), findsNothing);
      expect(find.text('home'), findsOneWidget);
    });
  });

  group('item form routes', () {
    testWidgets(
      'a create deep link without route args falls back to the list',
      (tester) async {
        final router = GoRouter(
          initialLocation: '/wishlist/w1',
          routes: [
            GoRoute(
              path: '/wishlist/:id',
              builder: (context, state) => const Scaffold(body: Text('list')),
              routes: [itemFormPageCreateRoute()],
            ),
          ],
        );
        addTearDown(router.dispose);
        await tester.pumpWidget(MaterialApp.router(routerConfig: router));

        router.go('/wishlist/w1/add-item');
        await tester.pumpAndSettle();

        expect(find.text('list'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('route extras', () {
    GoRouter newRouter() {
      final router = stateFixtureRouter();
      addTearDown(router.dispose);
      return router;
    }

    testWidgets('a create redirect without an id goes home', (tester) async {
      final context = await pumpRouterContext(tester);
      final router = newRouter();

      final result = await itemFormPageCreateRoute().redirect!(
        context,
        stateFixture(router, location: '/wishlist/add-item'),
      );

      expect(result, HomePage.route);
    });

    testWidgets('a create redirect with a blank id goes home', (tester) async {
      final context = await pumpRouterContext(tester);
      final router = newRouter();

      final result = await itemFormPageCreateRoute().redirect!(
        context,
        stateFixture(
          router,
          location: '/wishlist/add-item',
          pathParameters: const <String, String>{'id': '  '},
        ),
      );

      expect(result, HomePage.route);
    });

    testWidgets('a create redirect without args returns to the list', (
      tester,
    ) async {
      final context = await pumpRouterContext(tester);
      final router = newRouter();
      const wishlistId = 'w1';

      final result = await itemFormPageCreateRoute().redirect!(
        context,
        stateFixture(
          router,
          location: '/wishlist/$wishlistId/add-item',
          pathParameters: const <String, String>{'id': wishlistId},
        ),
      );

      expect(result, '/wishlist/$wishlistId');
    });

    testWidgets('a create redirect with args lets the form build', (
      tester,
    ) async {
      final context = await pumpRouterContext(tester);
      final router = newRouter();
      const wishlistId = 'w1';

      final result = await itemFormPageCreateRoute().redirect!(
        context,
        stateFixture(
          router,
          location: '/wishlist/$wishlistId/add-item',
          pathParameters: const <String, String>{'id': wishlistId},
          extra: CreateItemRouteArgs(),
        ),
      );

      expect(result, isNull);
    });

    testWidgets('a create builder without args is unavailable', (tester) async {
      final context = await pumpRouterContext(tester);
      final router = newRouter();

      final widget = pageChild(
        itemFormPageCreateRoute(),
        context,
        stateFixture(
          router,
          location: '/wishlist/w1/add-item',
          pathParameters: const <String, String>{'id': 'w1'},
        ),
      );

      expect(widget, isA<RouteUnavailablePage>());
    });

    testWidgets('a create builder without an id is unavailable', (
      tester,
    ) async {
      final context = await pumpRouterContext(tester);
      final router = newRouter();

      final widget = pageChild(
        itemFormPageCreateRoute(),
        context,
        stateFixture(
          router,
          location: '/wishlist/add-item',
          extra: CreateItemRouteArgs(),
        ),
      );

      expect(widget, isA<RouteUnavailablePage>());
    });

    testWidgets('a create builder with an id and args builds the form', (
      tester,
    ) async {
      final context = await pumpRouterContext(tester);
      final router = newRouter();
      const wishlistId = 'w1';
      final args = CreateItemRouteArgs();

      final widget = pageChild(
        itemFormPageCreateRoute(),
        context,
        stateFixture(
          router,
          location: '/wishlist/$wishlistId/add-item',
          pathParameters: const <String, String>{'id': wishlistId},
          extra: args,
        ),
      ) as ItemFormPage;

      expect(widget.wishlistId, wishlistId);
      expect(widget.leaveGuard, same(args.leaveGuard));
    });

    testWidgets('an item edit redirect without an extra is allowed', (
      tester,
    ) async {
      final context = await pumpRouterContext(tester);
      final router = newRouter();
      const wishlistId = 'w1';

      final allowed = await itemFormPageEditRoute().redirect!(
        context,
        stateFixture(
          router,
          location: '/wishlist/$wishlistId/item/i1/edit',
          pathParameters: const <String, String>{
            'id': wishlistId,
            'itemId': 'i1',
          },
        ),
      );

      expect(allowed, isNull);
    });

    testWidgets('an item edit redirect without a parent id goes home', (
      tester,
    ) async {
      final context = await pumpRouterContext(tester);
      final router = newRouter();

      final redirected = await itemFormPageEditRoute().redirect!(
        context,
        stateFixture(
          router,
          location: '/wishlist/item/i1/edit',
          pathParameters: const <String, String>{'itemId': 'i1'},
        ),
      );

      expect(redirected, HomePage.route);
    });

    testWidgets('an item edit redirect with a blank parent id goes home', (
      tester,
    ) async {
      final context = await pumpRouterContext(tester);
      final router = newRouter();

      final redirected = await itemFormPageEditRoute().redirect!(
        context,
        stateFixture(
          router,
          location: '/wishlist/item/i1/edit',
          pathParameters: const <String, String>{'id': '  ', 'itemId': 'i1'},
        ),
      );

      expect(redirected, HomePage.route);
    });

    testWidgets(
      'an item edit redirect without an item id returns to the list',
      (tester) async {
        final context = await pumpRouterContext(tester);
        final router = newRouter();
        const wishlistId = 'w1';

        final redirected = await itemFormPageEditRoute().redirect!(
          context,
          stateFixture(
            router,
            location: '/wishlist/$wishlistId/item/edit',
            pathParameters: const <String, String>{'id': wishlistId},
          ),
        );

        expect(redirected, '/wishlist/$wishlistId');
      },
    );

    testWidgets(
      'an item edit redirect with a blank item id returns to the list',
      (tester) async {
        final context = await pumpRouterContext(tester);
        final router = newRouter();
        const wishlistId = 'w1';

        final redirected = await itemFormPageEditRoute().redirect!(
          context,
          stateFixture(
            router,
            location: '/wishlist/$wishlistId/item/edit',
            pathParameters: const <String, String>{
              'id': wishlistId,
              'itemId': '  ',
            },
          ),
        );

        expect(redirected, '/wishlist/$wishlistId');
      },
    );

    testWidgets('an item edit builder without an extra builds the edit page', (
      tester,
    ) async {
      final context = await pumpRouterContext(tester);
      final router = newRouter();
      const wishlistId = 'w1';
      const itemId = 'i1';

      final widget = pageChild(
        itemFormPageEditRoute(),
        context,
        stateFixture(
          router,
          location: '/wishlist/$wishlistId/item/$itemId/edit',
          pathParameters: const <String, String>{
            'id': wishlistId,
            'itemId': itemId,
          },
        ),
      ) as ItemEditPage;

      expect(widget.wishlistId, wishlistId);
      expect(widget.itemId, itemId);
      expect(widget.leaveGuard, isNotNull);
    });

    testWidgets('an item edit route exits through the edit page guard', (
      tester,
    ) async {
      final context = await pumpRouterContext(tester);
      final router = newRouter();
      final route = itemFormPageEditRoute();
      final state = stateFixture(
        router,
        location: '/wishlist/w1/item/i1/edit',
        pathParameters: const <String, String>{'id': 'w1', 'itemId': 'i1'},
      );
      final editPage = pageChild(route, context, state) as ItemEditPage;
      editPage.leaveGuard.attach(() async => false);

      expect(await route.onExit!(context, state), isFalse);
    });

    testWidgets('an item edit builder without a parent id is not found', (
      tester,
    ) async {
      final context = await pumpRouterContext(tester);
      final router = newRouter();

      final widget = pageChild(
        itemFormPageEditRoute(),
        context,
        stateFixture(
          router,
          location: '/wishlist/item/i1/edit',
          pathParameters: const <String, String>{'itemId': 'i1'},
        ),
      ) as EntityNotFoundPage;

      expect(widget.title, ItemEditPage.notFoundTitle);
      expect(widget.message, ItemEditPage.notFoundMessage);
    });

    testWidgets('an item edit builder with a blank parent id is not found', (
      tester,
    ) async {
      final context = await pumpRouterContext(tester);
      final router = newRouter();

      final widget = pageChild(
        itemFormPageEditRoute(),
        context,
        stateFixture(
          router,
          location: '/wishlist/item/i1/edit',
          pathParameters: const <String, String>{'id': '  ', 'itemId': 'i1'},
        ),
      ) as EntityNotFoundPage;

      expect(widget.title, ItemEditPage.notFoundTitle);
      expect(widget.message, ItemEditPage.notFoundMessage);
    });

    testWidgets('an item edit builder without an item id is not found', (
      tester,
    ) async {
      final context = await pumpRouterContext(tester);
      final router = newRouter();

      final widget = pageChild(
        itemFormPageEditRoute(),
        context,
        stateFixture(
          router,
          location: '/wishlist/w1/item/edit',
          pathParameters: const <String, String>{'id': 'w1'},
        ),
      ) as EntityNotFoundPage;

      expect(widget.title, ItemEditPage.notFoundTitle);
      expect(widget.message, ItemEditPage.notFoundMessage);
    });

    testWidgets('an item edit builder with a blank item id is not found', (
      tester,
    ) async {
      final context = await pumpRouterContext(tester);
      final router = newRouter();

      final widget = pageChild(
        itemFormPageEditRoute(),
        context,
        stateFixture(
          router,
          location: '/wishlist/w1/item/edit',
          pathParameters: const <String, String>{'id': 'w1', 'itemId': '  '},
        ),
      ) as EntityNotFoundPage;

      expect(widget.title, ItemEditPage.notFoundTitle);
      expect(widget.message, ItemEditPage.notFoundMessage);
    });

    testWidgets('a wishlist edit redirect without an extra is allowed', (
      tester,
    ) async {
      final context = await pumpRouterContext(tester);
      final router = newRouter();
      const wishlistId = 'w1';

      final allowed = await wishlistFormPageEditRoute().redirect!(
        context,
        stateFixture(
          router,
          location: '/wishlist/$wishlistId/edit',
          pathParameters: const <String, String>{'id': wishlistId},
        ),
      );

      expect(allowed, isNull);
    });

    testWidgets('a wishlist edit redirect without an id goes home', (
      tester,
    ) async {
      final context = await pumpRouterContext(tester);
      final router = newRouter();

      final redirected = await wishlistFormPageEditRoute().redirect!(
        context,
        stateFixture(router, location: '/wishlist/edit'),
      );

      expect(redirected, HomePage.route);
    });

    testWidgets('a wishlist edit redirect with a blank id goes home', (
      tester,
    ) async {
      final context = await pumpRouterContext(tester);
      final router = newRouter();

      final redirected = await wishlistFormPageEditRoute().redirect!(
        context,
        stateFixture(
          router,
          location: '/wishlist/edit',
          pathParameters: const <String, String>{'id': '  '},
        ),
      );

      expect(redirected, HomePage.route);
    });

    testWidgets(
      'a wishlist edit builder without an extra builds the edit page',
      (tester) async {
        final context = await pumpRouterContext(tester);
        final router = newRouter();
        const wishlistId = 'w1';

        final widget = pageChild(
          wishlistFormPageEditRoute(),
          context,
          stateFixture(
            router,
            location: '/wishlist/$wishlistId/edit',
            pathParameters: const <String, String>{'id': wishlistId},
          ),
        ) as WishlistEditPage;

        expect(widget.wishlistId, wishlistId);
      },
    );

    testWidgets('a wishlist edit keeps a non-blank id untrimmed', (
      tester,
    ) async {
      final context = await pumpRouterContext(tester);
      final router = newRouter();
      const rawId = ' w1 ';

      final widget = pageChild(
        wishlistFormPageEditRoute(),
        context,
        stateFixture(
          router,
          location: '/wishlist/edit',
          pathParameters: const <String, String>{'id': rawId},
        ),
      ) as WishlistEditPage;

      expect(widget.wishlistId, rawId);
    });

    testWidgets('a wishlist edit builder without an id is not found', (
      tester,
    ) async {
      final context = await pumpRouterContext(tester);
      final router = newRouter();

      final widget = pageChild(
        wishlistFormPageEditRoute(),
        context,
        stateFixture(router, location: '/wishlist/edit'),
      ) as EntityNotFoundPage;

      expect(widget.title, WishlistEditPage.notFoundTitle);
      expect(widget.message, WishlistEditPage.notFoundMessage);
    });

    testWidgets('a wishlist edit builder with a blank id is not found', (
      tester,
    ) async {
      final context = await pumpRouterContext(tester);
      final router = newRouter();

      final widget = pageChild(
        wishlistFormPageEditRoute(),
        context,
        stateFixture(
          router,
          location: '/wishlist/edit',
          pathParameters: const <String, String>{'id': '  '},
        ),
      ) as EntityNotFoundPage;

      expect(widget.title, WishlistEditPage.notFoundTitle);
      expect(widget.message, WishlistEditPage.notFoundMessage);
    });

    testWidgets('a group edit redirect without an extra is allowed', (
      tester,
    ) async {
      final context = await pumpRouterContext(tester);
      final router = newRouter();
      const groupId = 'g1';

      final allowed = await groupFormPageEditRoute().redirect!(
        context,
        stateFixture(
          router,
          location: '/group/$groupId/edit',
          pathParameters: const <String, String>{'id': groupId},
        ),
      );

      expect(allowed, isNull);
    });

    testWidgets('a group edit redirect without an id goes home', (
      tester,
    ) async {
      final context = await pumpRouterContext(tester);
      final router = newRouter();

      final redirected = await groupFormPageEditRoute().redirect!(
        context,
        stateFixture(router, location: '/group/edit'),
      );

      expect(redirected, HomePage.route);
    });

    testWidgets('a group edit redirect with a blank id goes home', (
      tester,
    ) async {
      final context = await pumpRouterContext(tester);
      final router = newRouter();

      final redirected = await groupFormPageEditRoute().redirect!(
        context,
        stateFixture(
          router,
          location: '/group/edit',
          pathParameters: const <String, String>{'id': '  '},
        ),
      );

      expect(redirected, HomePage.route);
    });

    testWidgets('a group edit builder without an extra builds the edit page', (
      tester,
    ) async {
      final context = await pumpRouterContext(tester);
      final router = newRouter();
      const groupId = 'g1';

      final widget = pageChild(
        groupFormPageEditRoute(),
        context,
        stateFixture(
          router,
          location: '/group/$groupId/edit',
          pathParameters: const <String, String>{'id': groupId},
        ),
      ) as GroupEditPage;

      expect(widget.groupId, groupId);
    });

    testWidgets('a group edit builder without an id is not found', (
      tester,
    ) async {
      final context = await pumpRouterContext(tester);
      final router = newRouter();

      final widget = pageChild(
        groupFormPageEditRoute(),
        context,
        stateFixture(router, location: '/group/edit'),
      ) as EntityNotFoundPage;

      expect(widget.title, GroupEditPage.notFoundTitle);
      expect(widget.message, GroupEditPage.notFoundMessage);
    });

    testWidgets('a group edit builder with a blank id is not found', (
      tester,
    ) async {
      final context = await pumpRouterContext(tester);
      final router = newRouter();

      final widget = pageChild(
        groupFormPageEditRoute(),
        context,
        stateFixture(
          router,
          location: '/group/edit',
          pathParameters: const <String, String>{'id': '  '},
        ),
      ) as EntityNotFoundPage;

      expect(widget.title, GroupEditPage.notFoundTitle);
      expect(widget.message, GroupEditPage.notFoundMessage);
    });

    testWidgets('a wrong-typed verification extra shows the invalid link', (
      tester,
    ) async {
      final context = await pumpRouterContext(tester);
      final router = newRouter();

      final widget = pageChild(
        verificationPageRoute(),
        context,
        stateFixture(router, location: VerificationPage.route, extra: 42),
      );
      await tester.pumpWidget(MaterialApp(home: widget));

      expect(find.text('Invalid verification link.'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a missing invitation group shows the invalid link', (
      tester,
    ) async {
      final context = await pumpRouterContext(tester);
      final router = newRouter();

      final widget = pageChild(
        joinGroupPageRoute(),
        context,
        stateFixture(router, location: JoinGroupPage.route),
      );
      await tester.pumpWidget(MaterialApp(home: widget));

      expect(find.text('Invalid invitation link.'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('edit route deep links', () {
    const wishlistId = 'w1';
    const itemId = 'i1';
    const groupId = 'g1';
    final wishlist = Wishlist(
      id: wishlistId,
      name: 'Birthday',
      ownerId: 'owner',
    );
    final item = Item(id: itemId, name: 'Desk lamp');
    final group = Group(
      id: groupId,
      name: 'Family',
      ownerId: 'owner',
      members: const <String>['owner'],
    );

    late MockWishlistRepository wishlistRepository;
    late MockGroupRepository groupRepository;
    late MockItemRepository itemRepository;
    late MockAuthSession authSession;

    setUp(() async {
      await getIt.reset();
      getIt.registerSingleton<CreateWishlistUseCase>(
        MockCreateWishlistUseCase(),
      );
      getIt.registerSingleton<UpdateWishlistUseCase>(
        MockUpdateWishlistUseCase(),
      );
      getIt.registerSingleton<CreateGroupUseCase>(MockCreateGroupUseCase());
      getIt.registerSingleton<UpdateGroupUseCase>(MockUpdateGroupUseCase());
      getIt.registerSingleton<CreateItemUseCase>(MockCreateItemUseCase());
      getIt.registerSingleton<UpdateItemUseCase>(MockUpdateItemUseCase());
      getIt.registerSingleton<ResetClaimsUseCase>(MockResetClaimsUseCase());
      authSession = MockAuthSession();
      when(() => authSession.currentUserId).thenReturn('owner-uid');
      getIt.registerSingleton<AuthSession>(authSession);
      wishlistRepository = MockWishlistRepository();
      groupRepository = MockGroupRepository();
      itemRepository = MockItemRepository();
    });

    tearDown(getIt.reset);

    GoRouter editRouter(String initialLocation) {
      final router = GoRouter(
        initialLocation: initialLocation,
        routes: [
          GoRoute(
            path: '/',
            builder: (context, state) => const Scaffold(body: Text('home')),
          ),
          GoRoute(
            path: '/wishlist/:id',
            builder: (context, state) =>
                const Scaffold(body: Text('wishlist list')),
            routes: [
              itemFormPageCreateRoute(),
              wishlistFormPageEditRoute(),
              itemFormPageEditRoute(),
            ],
          ),
          GoRoute(
            path: '/group/:id',
            builder: (context, state) =>
                const Scaffold(body: Text('group details')),
            routes: [groupFormPageEditRoute()],
          ),
        ],
      );
      addTearDown(router.dispose);
      return router;
    }

    Future<void> pumpEditRouter(
      WidgetTester tester,
      GoRouter router, {
      List<Override> overrides = const [],
    }) async {
      await tester.pumpWidget(
        ProviderScope(
          retry: disableAutomaticRetry,
          overrides: overrides,
          child: MaterialApp.router(routerConfig: router),
        ),
      );
      await tester.pumpAndSettle();
    }

    String nameFieldText(WidgetTester tester) => tester
        .widget<TextFormField>(find.byType(TextFormField).first)
        .controller!
        .text;

    testWidgets(
      'a deep link to the wishlist edit route loads the wishlist by id',
      (tester) async {
        when(() => wishlistRepository.streamOne(wishlistId))
            .thenAnswer((_) => Stream.value(wishlist));
        final router = editRouter('/wishlist/$wishlistId/edit');

        await pumpEditRouter(
          tester,
          router,
          overrides: [
            wishlistRepositoryProvider.overrideWithValue(wishlistRepository),
          ],
        );

        expect(find.byType(WishlistFormPage), findsOneWidget);
        expect(find.text('wishlist list'), findsNothing);
        expect(nameFieldText(tester), 'Birthday');
      },
    );

    testWidgets('a deep link to the group edit route loads the group by id', (
      tester,
    ) async {
      when(() => groupRepository.streamOne(groupId))
          .thenAnswer((_) => Stream.value(group));
      final router = editRouter('/group/$groupId/edit');

      await pumpEditRouter(
        tester,
        router,
        overrides: [groupRepositoryProvider.overrideWithValue(groupRepository)],
      );

      expect(find.byType(GroupFormPage), findsOneWidget);
      expect(find.text('group details'), findsNothing);
      expect(nameFieldText(tester), 'Family');
    });

    testWidgets(
      'a deep link to the item edit route loads the item by its path ids',
      (tester) async {
        when(() => itemRepository.streamOne(itemId))
            .thenAnswer((_) => Stream.value(item));
        final router = editRouter('/wishlist/$wishlistId/item/$itemId/edit');

        await pumpEditRouter(
          tester,
          router,
          overrides: [
            itemRepositoryProvider(wishlistId)
                .overrideWithValue(itemRepository),
          ],
        );

        expect(find.byType(ItemFormPage), findsOneWidget);
        final page = tester.widget<ItemFormPage>(find.byType(ItemFormPage));
        expect(page.wishlistId, wishlistId);
        expect(page.item?.id, itemId);
        expect(nameFieldText(tester), 'Desk lamp');
      },
    );

    testWidgets('a missing wishlist edit target shows the fallback', (
      tester,
    ) async {
      when(() => wishlistRepository.streamOne(wishlistId))
          .thenAnswer((_) => Stream.error(StateError('missing')));
      final router = editRouter('/wishlist/$wishlistId/edit');

      await pumpEditRouter(
        tester,
        router,
        overrides: [
          wishlistRepositoryProvider.overrideWithValue(wishlistRepository),
        ],
      );

      expect(find.byType(EntityNotFoundPage), findsOneWidget);
      expect(find.text(WishlistEditPage.notFoundTitle), findsOneWidget);
      expect(find.text(WishlistEditPage.notFoundMessage), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a missing group edit target shows the fallback', (
      tester,
    ) async {
      when(() => groupRepository.streamOne(groupId))
          .thenAnswer((_) => Stream.error(StateError('missing')));
      final router = editRouter('/group/$groupId/edit');

      await pumpEditRouter(
        tester,
        router,
        overrides: [groupRepositoryProvider.overrideWithValue(groupRepository)],
      );

      expect(find.byType(EntityNotFoundPage), findsOneWidget);
      expect(find.text(GroupEditPage.notFoundTitle), findsOneWidget);
      expect(find.text(GroupEditPage.notFoundMessage), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a missing item edit target shows the fallback', (
      tester,
    ) async {
      when(() => itemRepository.streamOne(itemId))
          .thenAnswer((_) => Stream.error(StateError('missing')));
      final router = editRouter('/wishlist/$wishlistId/item/$itemId/edit');

      await pumpEditRouter(
        tester,
        router,
        overrides: [
          itemRepositoryProvider(wishlistId).overrideWithValue(itemRepository),
        ],
      );

      expect(find.byType(EntityNotFoundPage), findsOneWidget);
      expect(find.text(ItemEditPage.notFoundTitle), findsOneWidget);
      expect(find.text(ItemEditPage.notFoundMessage), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets(
      'navigating to the wishlist edit route by name puts its path in the URL',
      (tester) async {
        when(() => wishlistRepository.streamOne(wishlistId))
            .thenAnswer((_) => Stream.value(wishlist));
        final router = editRouter('/wishlist/$wishlistId');
        await pumpEditRouter(
          tester,
          router,
          overrides: [
            wishlistRepositoryProvider.overrideWithValue(wishlistRepository),
          ],
        );

        router.goNamed(
          WishlistFormPage.editRouteName,
          pathParameters: const <String, String>{'id': wishlistId},
        );
        await tester.pumpAndSettle();

        expect(
          router.routeInformationProvider.value.uri.path,
          '/wishlist/$wishlistId/edit',
        );
        expect(find.byType(WishlistFormPage), findsOneWidget);
      },
    );

    testWidgets(
      'navigating to the item edit route by name puts its path in the URL',
      (tester) async {
        when(() => itemRepository.streamOne(itemId))
            .thenAnswer((_) => Stream.value(item));
        final router = editRouter('/wishlist/$wishlistId');
        await pumpEditRouter(
          tester,
          router,
          overrides: [
            itemRepositoryProvider(wishlistId)
                .overrideWithValue(itemRepository),
          ],
        );

        router.goNamed(
          ItemFormPage.editRouteName,
          pathParameters: const <String, String>{
            'id': wishlistId,
            'itemId': itemId,
          },
        );
        await tester.pumpAndSettle();

        expect(
          router.routeInformationProvider.value.uri.path,
          '/wishlist/$wishlistId/item/$itemId/edit',
        );
        expect(find.byType(ItemFormPage), findsOneWidget);
      },
    );

    testWidgets(
      'navigating to the group edit route by name puts its path in the URL',
      (tester) async {
        when(() => groupRepository.streamOne(groupId))
            .thenAnswer((_) => Stream.value(group));
        final router = editRouter('/group/$groupId');
        await pumpEditRouter(
          tester,
          router,
          overrides: [
            groupRepositoryProvider.overrideWithValue(groupRepository),
          ],
        );

        router.goNamed(
          GroupFormPage.editRouteName,
          pathParameters: const <String, String>{'id': groupId},
        );
        await tester.pumpAndSettle();

        expect(
          router.routeInformationProvider.value.uri.path,
          '/group/$groupId/edit',
        );
        expect(find.byType(GroupFormPage), findsOneWidget);
      },
    );
  });
}

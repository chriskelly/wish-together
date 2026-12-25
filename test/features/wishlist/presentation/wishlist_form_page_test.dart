import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:mocktail/mocktail.dart';
import 'package:wishtogether/core/providers.dart';
import 'package:wishtogether/core/router.dart';
import 'package:wishtogether/core/service_locator.dart';
import 'package:wishtogether/features/wishlist/application/create_wishlist_use_case.dart';
import 'package:wishtogether/features/wishlist/application/update_wishlist_use_case.dart';
import 'package:wishtogether/features/wishlist/data/wishlist_repository.dart';
import 'package:wishtogether/features/wishlist/domain/wishlist.dart';
import 'package:wishtogether/features/wishlist/presentation/wishlist_form_page.dart';
import 'package:wishtogether/main.dart';

import '../../../support/focus_node.dart';

class MockCreateWishlistUseCase extends Mock implements CreateWishlistUseCase {}

class MockUpdateWishlistUseCase extends Mock implements UpdateWishlistUseCase {}

class MockWishlistRepository extends Mock implements WishlistRepository {}

void main() {
  late MockCreateWishlistUseCase createWishlistUseCase;
  late MockUpdateWishlistUseCase updateWishlistUseCase;
  late MockWishlistRepository wishlistRepository;

  setUpAll(() {
    registerFallbackValue(Wishlist(name: 'fallback', ownerId: 'owner'));
  });

  setUp(() async {
    await getIt.reset();
    createWishlistUseCase = MockCreateWishlistUseCase();
    updateWishlistUseCase = MockUpdateWishlistUseCase();
    getIt.registerSingleton<CreateWishlistUseCase>(createWishlistUseCase);
    getIt.registerSingleton<UpdateWishlistUseCase>(updateWishlistUseCase);
    wishlistRepository = MockWishlistRepository();
  });

  tearDown(getIt.reset);

  group('WishlistEditPage', () {
    testWidgets('loads the wishlist named by the path id into the edit form', (
      tester,
    ) async {
      const wishlistId = 'w1';
      final wishlist = Wishlist(
        id: wishlistId,
        name: 'Birthday',
        ownerId: 'owner',
      );
      when(() => wishlistRepository.streamOne(wishlistId))
          .thenAnswer((_) => Stream.value(wishlist));

      await tester.pumpWidget(
        ProviderScope(
          retry: disableAutomaticRetry,
          overrides: [
            wishlistRepositoryProvider.overrideWithValue(wishlistRepository),
          ],
          child: const MaterialApp(
            home: WishlistEditPage(wishlistId: wishlistId),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Edit Wishlist'), findsOneWidget);
      final nameField = tester.widget<TextFormField>(
        find.byType(TextFormField).first,
      );
      expect(nameField.controller!.text, 'Birthday');
      verify(() => wishlistRepository.streamOne(wishlistId)).called(1);
    });

    testWidgets('saves the loaded wishlist through a router parent', (
      tester,
    ) async {
      const wishlistId = 'w1';
      final wishlist = Wishlist(
        id: wishlistId,
        name: 'Birthday',
        ownerId: 'owner',
      );
      when(() => wishlistRepository.streamOne(wishlistId))
          .thenAnswer((_) => Stream.value(wishlist));
      when(() => updateWishlistUseCase.execute(any(), any()))
          .thenAnswer((_) async {});
      final router = GoRouter(
        initialLocation: '/wishlist/$wishlistId',
        routes: [
          GoRoute(
            path: '/wishlist/:id',
            builder: (context, state) =>
                const Scaffold(body: Text('wishlist list')),
            routes: [
              GoRoute(
                path: WishlistFormPage.editRoute,
                builder: (context, state) =>
                    WishlistEditPage(wishlistId: state.pathParameters['id']!),
              ),
            ],
          ),
        ],
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(
        ProviderScope(
          retry: disableAutomaticRetry,
          overrides: [
            wishlistRepositoryProvider.overrideWithValue(wishlistRepository),
          ],
          child: MaterialApp.router(routerConfig: router),
        ),
      );
      await tester.pumpAndSettle();
      router.go('/wishlist/$wishlistId/edit');
      await tester.pumpAndSettle();

      await tester.enterText(find.byType(TextFormField).first, 'Birthday 2');
      await tester.tap(find.text('Update Wishlist'));
      await tester.pumpAndSettle();

      expect(find.text('wishlist list'), findsOneWidget);
      expect(find.text('Update Wishlist'), findsNothing);
      expect(find.textContaining('Failed to save wishlist'), findsNothing);
      verify(() => updateWishlistUseCase.execute(wishlist, 'Birthday 2'))
          .called(1);
    });
  });

  testWidgets('a downward swipe drops focus and hides the keyboard', (
    tester,
  ) async {
    // Arrange: the name field has the keyboard up on a form too short to
    // scroll, so the gesture has to work on the page itself.
    tester.view.viewInsets = const FakeViewPadding(bottom: 300);
    addTearDown(tester.view.resetViewInsets);
    final router = GoRouter(
      initialLocation: WishlistFormPage.createRoute,
      routes: <RouteBase>[wishlistFormPageRoute()],
    );
    await tester.pumpWidget(WishTogetherApp(router: router));
    await tester.pump();
    await tester.showKeyboard(find.byType(TextFormField));
    await tester.pump();
    final focusNode = focusNodeOf(tester, find.byType(TextFormField));
    expect(focusNode.hasFocus, isTrue);

    // Act: start on the blank body below the form, not the app bar. This
    // short form has nothing to scroll, so the page's empty area is the
    // gesture surface the ticket needs to cover.
    final start =
        tester.getBottomLeft(find.byType(ElevatedButton)) + const Offset(0, 30);
    await tester.dragFrom(start, const Offset(0, 50));
    await tester.pump();

    // Assert
    expect(focusNode.hasFocus, isFalse);
    expect(tester.testTextInput.isVisible, isFalse);
  });
}

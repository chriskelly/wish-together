import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:wishtogether/core/providers.dart';
import 'package:wishtogether/features/auth/data/user_repository.dart';
import 'package:wishtogether/features/auth/domain/user.dart';
import 'package:wishtogether/features/group/presentation/group_wishlist_row.dart';
import 'package:wishtogether/features/wishlist/domain/wishlist.dart';

class MockUserRepository extends Mock implements UserRepository {}

void main() {
  const groupId = 'group-1';
  const ownerId = 'owner-uid';
  const viewerId = 'viewer-uid';
  const wishlistName = 'Moving Day';
  const ownerName = 'Priya';
  const unknownOwnerLabel = 'Owned by an unknown user';

  late MockUserRepository userRepository;

  final sharedWishlist = Wishlist(
    id: 'shared-1',
    name: wishlistName,
    ownerId: ownerId,
    sharedWithGroups: const [groupId],
  );

  final ownWishlist = Wishlist(
    id: 'own-1',
    name: wishlistName,
    ownerId: viewerId,
  );

  setUp(() {
    userRepository = MockUserRepository();
  });

  Future<void> pumpRow(WidgetTester tester, {Wishlist? wishlist}) {
    return tester.pumpWidget(
      ProviderScope(
        retry: disableAutomaticRetry,
        overrides: [userRepositoryProvider.overrideWithValue(userRepository)],
        child: MaterialApp(
          home: Scaffold(
            body: GroupWishlistRow(
              groupId: groupId,
              wishlist: wishlist ?? sharedWishlist,
              userId: viewerId,
            ),
          ),
        ),
      ),
    );
  }

  testWidgets('shows the unknown-owner copy when the owner has no name', (
    tester,
  ) async {
    // Arrange: the owner document exists but has no display name.
    when(() => userRepository.get(ownerId))
        .thenAnswer((_) async => User(id: ownerId));

    // Act
    await pumpRow(tester);
    await tester.pumpAndSettle();

    // Assert: the fallback is its own semantics node, announced apart from
    // the wishlist name.
    expect(find.text(unknownOwnerLabel), findsOneWidget);
    expect(find.semantics.byLabel(unknownOwnerLabel), findsOne);
  });

  testWidgets(
    'shows the unknown-owner copy when the owner name is whitespace',
    (tester) async {
      // Arrange: a stored name with no content once whitespace is ignored.
      const whitespaceName = '  \t ';
      when(
        () => userRepository.get(ownerId),
      ).thenAnswer((_) async => User(id: ownerId, displayName: whitespaceName));

      // Act
      await pumpRow(tester);
      await tester.pumpAndSettle();

      // Assert
      expect(find.text(unknownOwnerLabel), findsOneWidget);
    },
  );

  testWidgets('shows the owner display name when it has one', (tester) async {
    // Arrange
    when(() => userRepository.get(ownerId))
        .thenAnswer((_) async => User(id: ownerId, displayName: ownerName));

    // Act
    await pumpRow(tester);
    await tester.pumpAndSettle();

    // Assert
    expect(find.text('Owned by $ownerName'), findsOneWidget);
  });

  testWidgets(
    "shows Owned by you on the viewer's own wishlist without a name",
    (tester) async {
      // Arrange: the owner is the viewer, so the missing name is irrelevant.
      when(() => userRepository.get(viewerId))
          .thenAnswer((_) async => User(id: viewerId));

      // Act
      await pumpRow(tester, wishlist: ownWishlist);
      await tester.pumpAndSettle();

      // Assert
      expect(find.text('Owned by you'), findsOneWidget);
      expect(find.text(unknownOwnerLabel), findsNothing);
    },
  );

  testWidgets('shows Owned by you while the viewer profile read is pending', (
    tester,
  ) async {
    // Arrange: the viewer's own row does not need the profile read.
    final ownerRead = Completer<User>();
    when(() => userRepository.get(viewerId))
        .thenAnswer((_) => ownerRead.future);

    // Act
    await pumpRow(tester, wishlist: ownWishlist);
    await tester.pump();

    // Assert
    expect(find.text('Owned by you'), findsOneWidget);
    expect(find.text('Loading...'), findsNothing);
  });

  testWidgets('shows Owned by you when the viewer profile read fails', (
    tester,
  ) async {
    // Arrange: the owner is the viewer, so a failed profile read is irrelevant.
    when(() => userRepository.get(viewerId))
        .thenAnswer((_) async => throw StateError('missing'));

    // Act
    await pumpRow(tester, wishlist: ownWishlist);
    await tester.pumpAndSettle();

    // Assert
    expect(find.text('Owned by you'), findsOneWidget);
    expect(find.text(unknownOwnerLabel), findsNothing);
  });

  testWidgets('shows Loading... while the owner read is pending', (
    tester,
  ) async {
    // Arrange: a read that never completes.
    final ownerRead = Completer<User>();
    when(() => userRepository.get(ownerId)).thenAnswer((_) => ownerRead.future);

    // Act
    await pumpRow(tester);
    await tester.pump();

    // Assert
    expect(find.text('Loading...'), findsOneWidget);
  });

  testWidgets('shows the unknown-owner copy when the owner read fails', (
    tester,
  ) async {
    // Arrange: a missing profile or a failed read.
    when(() => userRepository.get(ownerId))
        .thenAnswer((_) async => throw StateError('missing'));

    // Act
    await pumpRow(tester);
    await tester.pumpAndSettle();

    // Assert
    expect(find.text(unknownOwnerLabel), findsOneWidget);
  });
}

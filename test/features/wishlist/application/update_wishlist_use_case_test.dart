import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:wishtogether/core/service_locator.dart';
import 'package:wishtogether/features/wishlist/application/update_wishlist_use_case.dart';
import 'package:wishtogether/features/wishlist/data/wishlist_repository.dart';
import 'package:wishtogether/features/wishlist/domain/wishlist.dart';

class MockWishlistRepository extends Mock implements WishlistRepository {}

void main() {
  group('UpdateWishlistUseCase', () {
    late MockWishlistRepository mockWishlistRepository;
    late UpdateWishlistUseCase updateWishlistUseCase;

    setUpAll(() {
      registerFallbackValue(Wishlist(name: 'test', ownerId: 'test'));
    });

    setUp(() {
      getIt.reset();
      mockWishlistRepository = MockWishlistRepository();
      getIt.registerSingleton<WishlistRepository>(mockWishlistRepository);
      updateWishlistUseCase = UpdateWishlistUseCase();
    });

    tearDown(() {
      getIt.reset();
    });

    test('should update only the wishlist name', () async {
      // Arrange
      const wishlistId = 'wishlist123';
      const newName = 'Updated Wishlist Name';
      final existingWishlist = Wishlist(
        id: wishlistId,
        name: 'Old Name',
        ownerId: 'owner123',
      );

      when(() => mockWishlistRepository.updateData(any(), any()))
          .thenAnswer((_) async => {});

      // Act
      await updateWishlistUseCase.execute(existingWishlist, newName);

      // Assert
      verify(
        () => mockWishlistRepository.updateData(wishlistId, {'name': newName}),
      ).called(1);
      verifyNever(() => mockWishlistRepository.update(any(), any()));
    });

    test('should throw without writing when the wishlist has no id', () async {
      // Arrange
      final wishlist = Wishlist(name: 'Old Name', ownerId: 'owner123');

      // Act & Assert
      await expectLater(
        updateWishlistUseCase.execute(wishlist, 'New Name'),
        throwsA(isA<TypeError>()),
      );
      verifyNever(() => mockWishlistRepository.updateData(any(), any()));
      verifyNever(() => mockWishlistRepository.update(any(), any()));
    });

    test('should propagate exceptions from WishlistRepository', () async {
      // Arrange
      final wishlist = Wishlist(
        id: 'wishlist123',
        name: 'Old Name',
        ownerId: 'owner123',
      );
      final exception = Exception('Failed to update wishlist');
      when(() => mockWishlistRepository.updateData(any(), any()))
          .thenThrow(exception);

      // Act & Assert
      expect(
        () => updateWishlistUseCase.execute(wishlist, 'New Name'),
        throwsException,
      );
    });

    test(
      'rename keeps a concurrently shared group and changes only name',
      () async {
        // Arrange: a form holds a stale copy while another device shares it.
        final fakeFirestore = FakeFirebaseFirestore();
        final wishlistRepository = WishlistRepository(firestore: fakeFirestore);
        const wishlistId = 'wishlist123';
        const ownerId = 'owner123';
        const originalGroupId = 'groupA';
        const concurrentGroupId = 'groupB';
        const newName = 'Updated Wishlist Name';
        final wishlistDoc = fakeFirestore
            .collection(Wishlist.collectionName)
            .doc(wishlistId);
        await wishlistDoc.set({
          'name': 'Old Name',
          'ownerId': ownerId,
          'sharedWithGroups': [originalGroupId],
        });
        final staleWishlist = Wishlist(
          id: wishlistId,
          name: 'Old Name',
          ownerId: ownerId,
          sharedWithGroups: [originalGroupId],
        );
        await wishlistDoc.update({
          'sharedWithGroups': [originalGroupId, concurrentGroupId],
        });
        getIt.reset();
        getIt.registerSingleton<WishlistRepository>(wishlistRepository);

        // Act
        await updateWishlistUseCase.execute(staleWishlist, newName);

        // Assert: the concurrent share survives, and the final document has
        // only `name` changed from the pre-rename state.
        final after = (await wishlistDoc.get()).data()!;
        expect(after, {
          'name': newName,
          'ownerId': ownerId,
          'sharedWithGroups': [originalGroupId, concurrentGroupId],
        });
      },
    );
  });
}

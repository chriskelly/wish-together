import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:wishtogether/core/service_locator.dart';
import 'package:wishtogether/features/group/application/update_group_use_case.dart';
import 'package:wishtogether/features/group/data/group_repository.dart';
import 'package:wishtogether/features/group/domain/group.dart';

class MockGroupRepository extends Mock implements GroupRepository {}

void main() {
  group('UpdateGroupUseCase', () {
    late MockGroupRepository mockGroupRepository;
    late UpdateGroupUseCase updateGroupUseCase;

    setUpAll(() {
      registerFallbackValue(Group(name: 'test', ownerId: 'test', members: []));
    });

    setUp(() {
      getIt.reset();
      mockGroupRepository = MockGroupRepository();
      getIt.registerSingleton<GroupRepository>(mockGroupRepository);
      updateGroupUseCase = UpdateGroupUseCase();
    });

    tearDown(() {
      getIt.reset();
    });

    test('should update only the group name', () async {
      // Arrange
      const groupId = 'group123';
      const newName = 'Updated Group Name';
      final existingGroup = Group(
        id: groupId,
        name: 'Old Name',
        ownerId: 'owner123',
        members: ['owner123'],
      );

      when(() => mockGroupRepository.updateData(any(), any()))
          .thenAnswer((_) async => {});

      // Act
      await updateGroupUseCase.execute(existingGroup, newName);

      // Assert
      verify(() => mockGroupRepository.updateData(groupId, {'name': newName}))
          .called(1);
      verifyNever(() => mockGroupRepository.update(any(), any()));
    });

    test('should throw without writing when the group has no id', () async {
      // Arrange
      final group = Group(
        name: 'Old Name',
        ownerId: 'owner123',
        members: ['owner123'],
      );

      // Act & Assert
      await expectLater(
        updateGroupUseCase.execute(group, 'New Name'),
        throwsA(isA<TypeError>()),
      );
      verifyNever(() => mockGroupRepository.updateData(any(), any()));
      verifyNever(() => mockGroupRepository.update(any(), any()));
    });

    test('should propagate exceptions from GroupRepository', () async {
      // Arrange
      final group = Group(
        id: 'group123',
        name: 'Old Name',
        ownerId: 'owner123',
        members: ['owner123'],
      );
      final exception = Exception('Failed to update group');
      when(() => mockGroupRepository.updateData(any(), any()))
          .thenThrow(exception);

      // Act & Assert
      expect(
        () => updateGroupUseCase.execute(group, 'New Name'),
        throwsException,
      );
    });

    test(
      'rename keeps a concurrently added member and changes only name',
      () async {
        // Arrange: a form holds a stale copy while another user joins.
        final fakeFirestore = FakeFirebaseFirestore();
        final groupRepository = GroupRepository(firestore: fakeFirestore);
        const groupId = 'group123';
        const ownerId = 'owner123';
        const joinedId = 'member456';
        const newName = 'Updated Group Name';
        final groupDoc = fakeFirestore
            .collection(Group.collectionName)
            .doc(groupId);
        await groupDoc.set({
          'name': 'Old Name',
          'ownerId': ownerId,
          'members': [ownerId],
        });
        final staleGroup = Group(
          id: groupId,
          name: 'Old Name',
          ownerId: ownerId,
          members: [ownerId],
        );
        await groupRepository.joinGroup(groupId, joinedId);
        getIt.reset();
        getIt.registerSingleton<GroupRepository>(groupRepository);

        // Act
        await updateGroupUseCase.execute(staleGroup, newName);

        // Assert: the concurrent member survives, and the final document has
        // only `name` changed from the pre-rename state — the change set the
        // owner-rename rule checks with `changed().hasOnly(['name'])`.
        final after = (await groupDoc.get()).data()!;
        expect(after, {
          'name': newName,
          'ownerId': ownerId,
          'members': [ownerId, joinedId],
        });
      },
    );
  });
}

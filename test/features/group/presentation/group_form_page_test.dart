import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:mocktail/mocktail.dart';
import 'package:wishtogether/core/providers.dart';
import 'package:wishtogether/core/service_locator.dart';
import 'package:wishtogether/features/group/application/create_group_use_case.dart';
import 'package:wishtogether/features/group/application/update_group_use_case.dart';
import 'package:wishtogether/features/group/data/group_repository.dart';
import 'package:wishtogether/features/group/domain/group.dart';
import 'package:wishtogether/features/group/presentation/group_form_page.dart';

class MockCreateGroupUseCase extends Mock implements CreateGroupUseCase {}

class MockUpdateGroupUseCase extends Mock implements UpdateGroupUseCase {}

class MockGroupRepository extends Mock implements GroupRepository {}

void main() {
  late MockCreateGroupUseCase createGroupUseCase;
  late MockUpdateGroupUseCase updateGroupUseCase;
  late MockGroupRepository groupRepository;

  setUpAll(() {
    registerFallbackValue(
      Group(name: 'fallback', ownerId: 'owner', members: const []),
    );
  });

  setUp(() async {
    await getIt.reset();
    createGroupUseCase = MockCreateGroupUseCase();
    updateGroupUseCase = MockUpdateGroupUseCase();
    getIt.registerSingleton<CreateGroupUseCase>(createGroupUseCase);
    getIt.registerSingleton<UpdateGroupUseCase>(updateGroupUseCase);
    groupRepository = MockGroupRepository();
  });

  tearDown(getIt.reset);

  group('GroupEditPage', () {
    testWidgets('loads the group named by the path id into the edit form', (
      tester,
    ) async {
      const groupId = 'g1';
      final group = Group(
        id: groupId,
        name: 'Family',
        ownerId: 'owner',
        members: const ['owner'],
      );
      when(() => groupRepository.streamOne(groupId))
          .thenAnswer((_) => Stream.value(group));

      await tester.pumpWidget(
        ProviderScope(
          retry: disableAutomaticRetry,
          overrides: [
            groupRepositoryProvider.overrideWithValue(groupRepository),
          ],
          child: const MaterialApp(home: GroupEditPage(groupId: groupId)),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Edit Group'), findsOneWidget);
      final nameField = tester.widget<TextFormField>(
        find.byType(TextFormField).first,
      );
      expect(nameField.controller!.text, 'Family');
      verify(() => groupRepository.streamOne(groupId)).called(1);
    });

    testWidgets('saves the loaded group through a router parent', (
      tester,
    ) async {
      const groupId = 'g1';
      final group = Group(
        id: groupId,
        name: 'Family',
        ownerId: 'owner',
        members: const ['owner'],
      );
      when(() => groupRepository.streamOne(groupId))
          .thenAnswer((_) => Stream.value(group));
      when(() => updateGroupUseCase.execute(any(), any()))
          .thenAnswer((_) async {});
      final router = GoRouter(
        initialLocation: '/group/$groupId',
        routes: [
          GoRoute(
            path: '/group/:id',
            builder: (context, state) =>
                const Scaffold(body: Text('group details')),
            routes: [
              GoRoute(
                path: GroupFormPage.editRoute,
                builder: (context, state) =>
                    GroupEditPage(groupId: state.pathParameters['id']!),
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
            groupRepositoryProvider.overrideWithValue(groupRepository),
          ],
          child: MaterialApp.router(routerConfig: router),
        ),
      );
      await tester.pumpAndSettle();
      router.go('/group/$groupId/edit');
      await tester.pumpAndSettle();

      await tester.enterText(find.byType(TextFormField).first, 'Renamed');
      await tester.tap(find.text('Update Group'));
      await tester.pumpAndSettle();

      expect(find.text('group details'), findsOneWidget);
      expect(find.text('Update Group'), findsNothing);
      expect(find.textContaining('Error saving group:'), findsNothing);
      verify(() => updateGroupUseCase.execute(group, 'Renamed')).called(1);
    });
  });
}

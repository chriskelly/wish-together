import 'package:wishtogether/core/service_locator.dart';
import 'package:wishtogether/features/group/data/group_repository.dart';
import 'package:wishtogether/features/group/domain/group.dart';

class UpdateGroupUseCase {
  /// Writes only `name`, so concurrent membership changes survive the rename.
  Future<void> execute(Group group, String newName) async {
    final groupRepository = getIt<GroupRepository>();

    await groupRepository.updateData(group.id!, {'name': newName});
  }
}

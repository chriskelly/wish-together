import 'package:wishtogether/core/service_locator.dart';
import 'package:wishtogether/features/wishlist/data/wishlist_repository.dart';
import 'package:wishtogether/features/wishlist/domain/wishlist.dart';

class UpdateWishlistUseCase {
  /// Writes only `name`, so concurrent group shares survive the rename.
  Future<void> execute(Wishlist wishlist, String newName) async {
    final wishlistRepository = getIt<WishlistRepository>();

    await wishlistRepository.updateData(wishlist.id!, {'name': newName});
  }
}

import 'package:flutter/foundation.dart' show TargetPlatform;
import 'package:package_info_plus/package_info_plus.dart';

/// Whether the app is running as a native iOS build.
///
/// Web reports the browser's OS as `defaultTargetPlatform`, so iOS Safari
/// resolves to [TargetPlatform.iOS] and the [isWeb] exclusion cannot be folded
/// into [platform]. Pure so every gate that depends on it can be pinned by a
/// VM test, where `kIsWeb` is a compile-time constant.
bool isNativeIos({required bool isWeb, required TargetPlatform platform}) =>
    !isWeb && platform == TargetPlatform.iOS;

/// Loads the running app's package metadata.
///
/// Injectable because the production implementation,
/// `PackageInfo.fromPlatform`, is a plugin call that cannot run in a unit test.
typedef PackageInfoLoader = Future<PackageInfo> Function();

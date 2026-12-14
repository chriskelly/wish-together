import 'package:flutter/foundation.dart' show TargetPlatform;
import 'package:flutter_test/flutter_test.dart';
import 'package:wishtogether/core/platform_info.dart';

void main() {
  group('isNativeIos', () {
    test('is true on native iOS', () {
      expect(isNativeIos(isWeb: false, platform: TargetPlatform.iOS), isTrue);
    });

    test('is false on web even when the browser reports iOS', () {
      // kIsWeb is a compile-time constant, so the browser is simulated here.
      expect(isNativeIos(isWeb: true, platform: TargetPlatform.iOS), isFalse);
    });

    test('is false on Android', () {
      expect(
        isNativeIos(isWeb: false, platform: TargetPlatform.android),
        isFalse,
      );
    });

    test('is false on macOS', () {
      expect(
        isNativeIos(isWeb: false, platform: TargetPlatform.macOS),
        isFalse,
      );
    });
  });
}

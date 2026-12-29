import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wishtogether/common/widgets/confirmation_dialog.dart';
import 'package:wishtogether/core/theme.dart';

const openLabel = 'Open dialog';
const confirmLabel = 'Delete';
const explicitColour = Color(0xFF00FF00);
const genericContent = 'Are you sure you want to delete this wishlist?';

void main() {
  group('deleteConfirmationContent', () {
    test('quotes the object name in the permanent-delete sentence', () {
      expect(
        deleteConfirmationContent('Beach trip', fallback: genericContent),
        'Are you sure you want to permanently delete "Beach trip"?',
      );
    });

    test('trims surrounding whitespace before quoting the name', () {
      expect(
        deleteConfirmationContent('  Beach trip  ', fallback: genericContent),
        'Are you sure you want to permanently delete "Beach trip"?',
      );
    });

    test('keeps quotes and special characters in the name literal', () {
      expect(
        deleteConfirmationContent('Mo\'s "Big" List', fallback: genericContent),
        'Are you sure you want to permanently delete "Mo\'s "Big" List"?',
      );
    });

    test('uses the fallback when the name is blank', () {
      expect(
        deleteConfirmationContent('', fallback: genericContent),
        genericContent,
      );
    });

    test('uses the fallback when the name is only whitespace', () {
      expect(
        deleteConfirmationContent('   ', fallback: genericContent),
        genericContent,
      );
    });
  });

  testWidgets('the confirm action defaults to the error role', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: lightTheme,
        home: const Scaffold(body: _DialogHost()),
      ),
    );

    await tester.tap(find.text(openLabel));
    await tester.pumpAndSettle();

    expect(
      tester.widget<Text>(find.text(confirmLabel)).style!.color,
      lightTheme.colorScheme.error,
    );
  });

  testWidgets('an explicit confirm colour still wins', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: lightTheme,
        home: const Scaffold(body: _DialogHost(confirmColor: explicitColour)),
      ),
    );

    await tester.tap(find.text(openLabel));
    await tester.pumpAndSettle();

    expect(
      tester.widget<Text>(find.text(confirmLabel)).style!.color,
      explicitColour,
    );
  });
}

class _DialogHost extends StatelessWidget {
  final Color? confirmColor;

  const _DialogHost({this.confirmColor});

  @override
  Widget build(BuildContext context) {
    return TextButton(
      onPressed: () => showConfirmationDialog(
        context: context,
        title: 'Confirm Deletion',
        content: 'Are you sure?',
        confirmText: confirmLabel,
        confirmColor: confirmColor,
      ),
      child: const Text(openLabel),
    );
  }
}

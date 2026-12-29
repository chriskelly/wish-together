import 'package:flutter/material.dart';

/// The delete-confirmation sentence for [name], or [fallback] when it is blank.
///
/// The stored name is trimmed so legacy padding does not appear inside the
/// quotes; a blank name keeps the generic sentence instead of empty quotes.
String deleteConfirmationContent(String name, {required String fallback}) {
  final trimmed = name.trim();
  return trimmed.isEmpty
      ? fallback
      : 'Are you sure you want to permanently delete "$trimmed"?';
}

/// A reusable confirmation dialog for destructive actions.
///
/// Shows a dialog with a title, content message, Cancel button, and a
/// destructive action button (e.g., Delete, Remove, Leave).
///
/// Returns `true` if the user confirmed the action, `false` if cancelled.
Future<bool?> showConfirmationDialog({
  required BuildContext context,
  required String title,
  required String content,
  required String confirmText,
  Color? confirmColor,
}) {
  return showDialog<bool>(
    context: context,
    builder: (BuildContext dialogContext) {
      // A default parameter cannot read the theme, so the destructive colour
      // resolves here, where the dialog's context exists.
      final destructive =
          confirmColor ?? Theme.of(dialogContext).colorScheme.error;
      return AlertDialog(
        title: Text(title),
        content: Text(content),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(confirmText, style: TextStyle(color: destructive)),
          ),
        ],
      );
    },
  );
}

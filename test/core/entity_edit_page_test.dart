import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wishtogether/core/entity_edit_page.dart';
import 'package:wishtogether/core/providers.dart';

class _StatefulProbe extends StatefulWidget {
  const _StatefulProbe({required this.value});

  final int value;

  @override
  State<_StatefulProbe> createState() => _StatefulProbeState();
}

class _StatefulProbeState extends State<_StatefulProbe> {
  int _count = 0;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Column(
        children: [
          Text('value ${widget.value}'),
          Text('count $_count'),
          TextButton(
            onPressed: () => setState(() => _count += 1),
            child: const Text('increment'),
          ),
        ],
      ),
    );
  }
}

void main() {
  const notFoundTitle = 'Thing Not Found';
  const notFoundMessage = 'This thing is unavailable.';

  Future<void> pumpLoader(
    WidgetTester tester,
    StreamProvider<int> provider, {
    Widget Function(int value)? builder,
  }) {
    return tester.pumpWidget(
      ProviderScope(
        retry: disableAutomaticRetry,
        child: MaterialApp(
          home: EntityEditLoader<int>(
            watch: (ref) => ref.watch(provider),
            notFoundTitle: notFoundTitle,
            notFoundMessage: notFoundMessage,
            builder: builder ?? (value) => Scaffold(body: Text('value $value')),
          ),
        ),
      ),
    );
  }

  testWidgets('shows a spinner while the stream is loading', (tester) async {
    final controller = StreamController<int>();
    addTearDown(controller.close);
    final provider = StreamProvider<int>(
      (ref) => controller.stream,
      isAutoDispose: true,
    );

    await pumpLoader(tester, provider);
    await tester.pump();

    expect(find.byType(CircularProgressIndicator), findsOneWidget);
  });

  testWidgets('builds the child once a value arrives', (tester) async {
    final provider = StreamProvider<int>(
      (ref) => Stream<int>.value(7),
      isAutoDispose: true,
    );

    await pumpLoader(tester, provider);
    await tester.pumpAndSettle();

    expect(find.text('value 7'), findsOneWidget);
  });

  testWidgets('shows the not-found fallback for an initial error', (
    tester,
  ) async {
    final provider = StreamProvider<int>(
      (ref) => Stream<int>.error(StateError('missing')),
      isAutoDispose: true,
    );

    await pumpLoader(tester, provider);
    await tester.pumpAndSettle();

    expect(find.text(notFoundTitle), findsOneWidget);
    expect(find.text(notFoundMessage), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('stops watching after an initial error so the stream cancels', (
    tester,
  ) async {
    var cancelled = false;
    final controller = StreamController<int>(onCancel: () => cancelled = true);
    addTearDown(controller.close);
    final provider = StreamProvider<int>(
      (ref) => controller.stream,
      isAutoDispose: true,
    );
    await pumpLoader(tester, provider);

    controller.addError(StateError('missing'));
    await tester.pump();
    await tester.pump();
    await tester.pump();

    expect(cancelled, isTrue);
  });

  testWidgets('keeps the built child and its state when the stream errors', (
    tester,
  ) async {
    final controller = StreamController<int>();
    addTearDown(controller.close);
    final provider = StreamProvider<int>(
      (ref) => controller.stream,
      isAutoDispose: true,
    );
    await pumpLoader(
      tester,
      provider,
      builder: (value) => _StatefulProbe(value: value),
    );
    controller.add(7);
    await tester.pumpAndSettle();
    await tester.tap(find.text('increment'));
    await tester.pump();

    controller.addError(StateError('offline'));
    await tester.pumpAndSettle();

    expect(find.text('count 1'), findsOneWidget);
    expect(find.text(notFoundTitle), findsNothing);
  });
}

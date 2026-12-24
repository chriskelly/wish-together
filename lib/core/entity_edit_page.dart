import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Full-screen fallback for an edit route whose entity cannot be read.
class EntityNotFoundPage extends StatelessWidget {
  const EntityNotFoundPage({
    super.key,
    required this.title,
    required this.message,
  });

  final String title;
  final String message;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(title)),
      body: Center(child: Text(message)),
    );
  }
}

/// Loads the entity an edit route edits and builds its form while it is there.
///
/// A retained value wins over a later stream error, so a loaded form stays in
/// place. A terminal initial error stops the watch after the frame so the
/// auto-disposed stream cancels instead of staying subscribed under the
/// fallback; leaving and re-entering the route is the retry.
class EntityEditLoader<T> extends ConsumerStatefulWidget {
  const EntityEditLoader({
    super.key,
    required this.watch,
    required this.notFoundTitle,
    required this.notFoundMessage,
    required this.builder,
  });

  final AsyncValue<T> Function(WidgetRef ref) watch;
  final String notFoundTitle;
  final String notFoundMessage;
  final Widget Function(T value) builder;

  @override
  ConsumerState<EntityEditLoader<T>> createState() =>
      _EntityEditLoaderState<T>();
}

class _EntityEditLoaderState<T> extends ConsumerState<EntityEditLoader<T>> {
  bool _stopped = false;

  void _stopWatching() {
    if (!mounted || _stopped) {
      return;
    }
    setState(() {
      _stopped = true;
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_stopped) {
      return _notFound();
    }
    final async = widget.watch(ref);
    final value = async.value;
    if (value != null) {
      return widget.builder(value);
    }
    if (async.isLoading) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    WidgetsBinding.instance.addPostFrameCallback((_) => _stopWatching());
    return _notFound();
  }

  Widget _notFound() => EntityNotFoundPage(
    title: widget.notFoundTitle,
    message: widget.notFoundMessage,
  );
}

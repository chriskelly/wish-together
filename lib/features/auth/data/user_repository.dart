import 'dart:async';
import 'dart:math' as math;

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:wishtogether/core/data/firebase_repository.dart';
import 'package:wishtogether/core/logging/app_event.dart';
import 'package:wishtogether/features/auth/domain/user.dart';

class UserRepository extends FirebaseRepository<User> {
  /// Firestore accepts at most 30 comparison values in a `whereIn` query.
  static const int _whereInBatchSize = 30;

  UserRepository({super.firestore}) : super(User.collectionName);

  @override
  User fromFirestore(DocumentSnapshot doc) {
    final data = doc.data() as Map<String, dynamic>;
    return User.fromMap(data, doc.id);
  }

  @override
  Map<String, dynamic> toFirestore(User user) {
    return user.toMap();
  }

  Future<User> getOrCreateUser(
    String uid, {
    String? email,
    String? displayName,
    String? phoneNumber,
  }) async {
    // Both raw calls go through the base seam: this override bypasses `get`
    // and `add`, and an unguarded read here fails completely silently.
    final existing = await reportingFuture(FirestoreOp.get, () async {
      final doc = await instance.collection(collectionPath).doc(uid).get();
      return doc.exists ? fromFirestore(doc) : null;
    });
    if (existing != null) {
      return existing;
    }

    final newUser = User(
      email: email,
      displayName: displayName,
      phoneNumber: phoneNumber,
    );
    await reportingFuture(
      FirestoreOp.write,
      () => instance
          .collection(collectionPath)
          .doc(uid)
          .set(toFirestore(newUser)),
    );
    return get(uid);
  }

  /// Streams the users whose document ids are in [userIds].
  ///
  /// Firestore caps `whereIn` at 30 values, so the ids are split into batches
  /// and the batch streams are combined into one list. Group membership is
  /// uncapped, so a group can name more ids than one query accepts. The
  /// returned stream is single-subscription.
  Stream<List<User>> streamUsersFromIds(List<String> userIds) {
    if (userIds.isEmpty) {
      return Stream.value([]);
    }
    final streams = <Stream<List<User>>>[];
    for (var start = 0; start < userIds.length; start += _whereInBatchSize) {
      final end = math.min(start + _whereInBatchSize, userIds.length);
      streams.add(
        streamWhere(FieldPath.documentId, whereIn: userIds.sublist(start, end)),
      );
    }
    return _combineBatches(streams);
  }

  /// Combines one stream per batch into a single member list.
  ///
  /// Waits for every batch's first snapshot before emitting, then re-emits the
  /// flattened lists whenever any batch changes, so a listener never sees a
  /// partially loaded member list. While a batch is in error, updates from the
  /// other batches are held back so stale data cannot replace the error state
  /// until the failed batch recovers.
  Stream<List<User>> _combineBatches(List<Stream<List<User>>> streams) {
    late final StreamController<List<User>> controller;
    final subscriptions = <StreamSubscription<List<User>>>[];
    final latest = List<List<User>?>.filled(streams.length, null);
    final inError = List<bool>.filled(streams.length, false);
    var done = 0;

    void emitCombined() {
      controller.add(<User>[for (final batch in latest) ...batch!]);
    }

    Future<void> cancelSubscriptions() =>
        Future.wait(subscriptions.map((subscription) => subscription.cancel()));

    void closeTerminally() {
      unawaited(cancelSubscriptions());
      if (!controller.isClosed) {
        controller.close();
      }
    }

    controller = StreamController<List<User>>(
      onListen: () {
        for (var index = 0; index < streams.length; index++) {
          subscriptions.add(
            streams[index].listen(
              (users) {
                if (controller.isClosed) return;
                latest[index] = users;
                inError[index] = false;
                if (latest.every((batch) => batch != null) &&
                    !inError.contains(true)) {
                  emitCombined();
                }
              },
              onError: (Object error, StackTrace stackTrace) {
                if (controller.isClosed) return;
                inError[index] = true;
                controller.addError(error, stackTrace);
              },
              onDone: () {
                if (controller.isClosed) return;
                // A batch that ends in error can never recover, so close the
                // combined stream instead of holding the other subscriptions
                // open on a list that can never be complete.
                if (inError[index]) {
                  closeTerminally();
                  return;
                }
                done++;
                if (done == streams.length) {
                  controller.close();
                }
              },
            ),
          );
        }
      },
      onCancel: cancelSubscriptions,
    );
    return controller.stream;
  }
}

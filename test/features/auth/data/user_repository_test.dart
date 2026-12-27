import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wishtogether/core/logging/app_event.dart';
import 'package:wishtogether/core/logging/app_log.dart';
import 'package:wishtogether/core/logging/log_sink.dart';
import 'package:wishtogether/core/service_locator.dart';
import 'package:wishtogether/features/auth/data/user_repository.dart';
import 'package:wishtogether/features/auth/domain/user.dart';

import '../../../core/logging/recording_sink.dart';

/// Fails before any Firestore call, to pin the open path's guard.
class ThrowingFirestore extends FakeFirebaseFirestore {
  @override
  CollectionReference<Map<String, dynamic>> collection(String collectionPath) {
    throw StateError('read failed');
  }
}

/// Fails while mapping, which is what a malformed member document does.
class ThrowingUserRepository extends UserRepository {
  ThrowingUserRepository({super.firestore});

  @override
  User fromFirestore(DocumentSnapshot doc) => throw TypeError();
}

/// Fails while building the create payload, which the write guard covers.
class UnwritableUserRepository extends UserRepository {
  UnwritableUserRepository({super.firestore});

  @override
  Map<String, dynamic> toFirestore(User user) =>
      throw StateError('write failed');
}

/// Serves one controllable stream per `whereIn` batch so tests can drive
/// ordering and errors a live listener cannot force.
class ControlledUserRepository extends UserRepository {
  ControlledUserRepository(this.batchStreams, {super.firestore});

  final List<Stream<List<User>>> batchStreams;
  final List<List<String>> requestedBatches = <List<String>>[];
  var _next = 0;

  @override
  Stream<List<User>> streamWhere(
    Object field, {
    Object? isEqualTo,
    Object? isNotEqualTo,
    Object? isLessThan,
    Object? isLessThanOrEqualTo,
    Object? isGreaterThan,
    Object? isGreaterThanOrEqualTo,
    Object? arrayContains,
    List<Object?>? arrayContainsAny,
    List<Object?>? whereIn,
    List<Object?>? whereNotIn,
    bool? isNull,
  }) {
    requestedBatches.add(whereIn!.cast<String>());
    return batchStreams[_next++];
  }
}

void main() {
  group('UserRepository', () {
    late FakeFirebaseFirestore fakeFirestore;
    late UserRepository userRepository;

    setUp(() {
      fakeFirestore = FakeFirebaseFirestore();
      userRepository = UserRepository(firestore: fakeFirestore);
    });

    test(
      'streamUsersFromIds should return a stream of users for the given IDs',
      () async {
        // 1. Setup: Create and add users to the fake database
        final user1 = User(id: 'user1', displayName: 'Alice');
        final user2 = User(id: 'user2', displayName: 'Bob');
        final user3 = User(
          id: 'user3',
          displayName: 'Charlie',
        ); // This user won't be queried

        await fakeFirestore
            .collection(User.collectionName)
            .doc(user1.id)
            .set(user1.toMap());
        await fakeFirestore
            .collection(User.collectionName)
            .doc(user2.id)
            .set(user2.toMap());
        await fakeFirestore
            .collection(User.collectionName)
            .doc(user3.id)
            .set(user3.toMap());

        final userIds = ['user1', 'user2'];

        // 2. Act: Call the method to get the stream
        final stream = userRepository.streamUsersFromIds(userIds);

        // 3. Assert: Check if the stream emits the correct list of users
        expect(
          stream,
          emitsInOrder([
            (List<User> users) {
              expect(users.length, 2);
              expect(
                users.any((u) => u.id == 'user1' && u.displayName == 'Alice'),
                isTrue,
              );
              expect(
                users.any((u) => u.id == 'user2' && u.displayName == 'Bob'),
                isTrue,
              );
              return true; // Return true if all checks pass
            },
          ]),
        );
      },
    );

    test(
      'streamUsersFromIds reads more than thirty users across chunked queries',
      () async {
        // ARRANGE: 35 users crosses Firestore's 30-value `whereIn` cap. With a
        // single unbounded query the fake throws once it evaluates a document.
        final userIds = List<String>.generate(35, (index) => 'user-$index');
        for (final id in userIds) {
          await fakeFirestore.collection(User.collectionName).doc(id).set(
            <String, dynamic>{'displayName': id},
          );
        }

        // ACT
        final users = await userRepository.streamUsersFromIds(userIds).first;

        // ASSERT
        expect(users, hasLength(userIds.length));
        expect(users.map((user) => user.id).toSet(), userIds.toSet());
      },
    );

    test(
      'streamUsersFromIds re-emits the merged list when a later batch changes',
      () async {
        // ARRANGE: 31 users, so the last id sits in the second batch.
        final userIds = List<String>.generate(31, (index) => 'user-$index');
        for (final id in userIds) {
          await fakeFirestore.collection(User.collectionName).doc(id).set(
            <String, dynamic>{'displayName': id},
          );
        }
        final firstEmission = Completer<List<User>>();
        final secondEmission = Completer<List<User>>();
        var emissions = 0;
        final subscription = userRepository.streamUsersFromIds(userIds).listen((
          users,
        ) {
          emissions++;
          if (emissions == 1) {
            firstEmission.complete(users);
          } else if (emissions == 2) {
            secondEmission.complete(users);
          }
        });
        addTearDown(subscription.cancel);

        // ACT: wait for the initial merged list, then update a user in the
        // second batch.
        expect(await firstEmission.future, hasLength(userIds.length));
        await fakeFirestore
            .collection(User.collectionName)
            .doc('user-30')
            .update(<String, dynamic>{'displayName': 'Renamed'});

        // ASSERT: the next emission still holds both batches, with the update.
        final updated = await secondEmission.future;
        expect(updated, hasLength(userIds.length));
        expect(
          updated.firstWhere((user) => user.id == 'user-30').displayName,
          'Renamed',
        );
      },
    );

    test('streamUsersFromIds suppresses stale data while a batch is in error '
        'and re-emits when it recovers', () async {
      // ARRANGE: two controllable batches for 31 ids.
      final firstBatch = StreamController<List<User>>();
      final secondBatch = StreamController<List<User>>();
      addTearDown(firstBatch.close);
      addTearDown(secondBatch.close);
      final repository = ControlledUserRepository(<Stream<List<User>>>[
        firstBatch.stream,
        secondBatch.stream,
      ], firestore: FakeFirebaseFirestore());
      final userIds = List<String>.generate(31, (index) => 'user-$index');
      final emissions = <List<User>>[];
      final errors = <Object>[];
      final subscription = repository
          .streamUsersFromIds(userIds)
          .listen(emissions.add, onError: errors.add);
      addTearDown(subscription.cancel);

      firstBatch.add(<User>[User(id: 'user-0', displayName: 'Alice')]);
      await pumpEventQueue();
      expect(emissions, isEmpty, reason: 'waits for every batch');

      secondBatch.add(<User>[User(id: 'user-30', displayName: 'Zoe')]);
      await pumpEventQueue();
      expect(emissions, hasLength(1));
      expect(emissions.single.map((user) => user.id), <String>[
        'user-0',
        'user-30',
      ]);

      secondBatch.addError(StateError('boom'));
      await pumpEventQueue();
      expect(errors, hasLength(1));

      // The other batch updating must not replace the error with stale data
      // from the failed batch.
      firstBatch.add(<User>[User(id: 'user-0', displayName: 'Alicia')]);
      await pumpEventQueue();
      expect(emissions, hasLength(1));

      // Recovery emits fresh data from both batches.
      secondBatch.add(<User>[User(id: 'user-30', displayName: 'Zoe B')]);
      await pumpEventQueue();
      expect(emissions, hasLength(2));
      expect(emissions.last.map((user) => user.displayName), <String>[
        'Alicia',
        'Zoe B',
      ]);
    });

    test(
      'streamUsersFromIds splits ids into batches of at most thirty',
      () async {
        final controllers = List<StreamController<List<User>>>.generate(
          3,
          (_) => StreamController<List<User>>(),
        );
        addTearDown(() async {
          for (final controller in controllers) {
            await controller.close();
          }
        });
        final repository = ControlledUserRepository(<Stream<List<User>>>[
          for (final controller in controllers) controller.stream,
        ], firestore: FakeFirebaseFirestore());
        final userIds = List<String>.generate(61, (index) => 'user-$index');

        final subscription = repository
            .streamUsersFromIds(userIds)
            .listen((_) {});
        addTearDown(subscription.cancel);
        await pumpEventQueue();

        expect(repository.requestedBatches.map((batch) => batch.length), <int>[
          30,
          30,
          1,
        ]);
      },
    );

    test('streamUsersFromIds closes the combined stream when a batch ends in error', () async {
      final firstBatch = StreamController<List<User>>();
      final secondBatch = StreamController<List<User>>();
      addTearDown(firstBatch.close);
      addTearDown(secondBatch.close);
      final repository = ControlledUserRepository(<Stream<List<User>>>[
        firstBatch.stream,
        secondBatch.stream,
      ], firestore: FakeFirebaseFirestore());
      final userIds = List<String>.generate(31, (index) => 'user-$index');
      final errors = <Object>[];
      var done = false;
      repository
          .streamUsersFromIds(userIds)
          .listen((_) {}, onError: errors.add, onDone: () => done = true);

      firstBatch.addError(StateError('boom'));
      await firstBatch.close();
      await pumpEventQueue();

      expect(errors, hasLength(1));
      expect(done, isTrue);
      expect(secondBatch.hasListener, isFalse);
    });

    test(
      'streamUsersFromIds cancels every batch subscription on cancel',
      () async {
        final firstBatch = StreamController<List<User>>();
        final secondBatch = StreamController<List<User>>();
        addTearDown(firstBatch.close);
        addTearDown(secondBatch.close);
        final repository = ControlledUserRepository(<Stream<List<User>>>[
          firstBatch.stream,
          secondBatch.stream,
        ], firestore: FakeFirebaseFirestore());
        final userIds = List<String>.generate(31, (index) => 'user-$index');

        final subscription = repository
            .streamUsersFromIds(userIds)
            .listen((_) {});
        await pumpEventQueue();
        expect(firstBatch.hasListener, isTrue);
        expect(secondBatch.hasListener, isTrue);

        await subscription.cancel();

        expect(firstBatch.hasListener, isFalse);
        expect(secondBatch.hasListener, isFalse);
      },
    );

    test(
      'streamUsersFromIds returns a single-subscription stream at every size',
      () async {
        for (final count in <int>[0, 1, 31]) {
          final userIds = List<String>.generate(
            count,
            (index) => 'user-$index',
          );
          final stream = userRepository.streamUsersFromIds(userIds);
          final subscription = stream.listen((_) {});

          expect(
            () => stream.listen((_) {}),
            throwsStateError,
            reason: '$count ids should still be single-subscription',
          );
          await subscription.cancel();
        }
      },
    );

    test(
      'streamUsersFromIds should return an empty stream if ID list is empty',
      () async {
        // 1. Setup: No users needed, just an empty list
        final userIds = <String>[];

        // 2. Act: Call the method with an empty list
        final stream = userRepository.streamUsersFromIds(userIds);

        // 3. Assert: Expect the stream to emit an empty list
        expect(stream, emitsInOrder([[]]));
      },
    );
  });

  group('UserRepository diagnostics', () {
    const String uid = 'user1';
    late RecordingSink sink;

    setUp(() {
      sink = RecordingSink();
      getIt.registerSingleton<AppLog>(
        AppLog(session: testSession, sinks: <LogSink>[sink]),
      );
      addTearDown(getIt.reset);
    });

    test('reports a failed profile read', () async {
      // Arrange
      final repository = UserRepository(firestore: ThrowingFirestore());

      // Act & Assert
      await expectLater(
        repository.getOrCreateUser(uid),
        throwsA(isA<StateError>()),
      );

      final event = sink.eventsOf<FirestoreErrorEvent>().single;
      expect(event.op, FirestoreOp.get);
      expect(event.collection, User.collectionName);
    });

    test('reports a failed profile create', () async {
      // Arrange: the read finds nothing, so the create write runs and fails
      // while building its payload.
      final repository = UnwritableUserRepository(
        firestore: FakeFirebaseFirestore(),
      );

      // Act & Assert
      await expectLater(
        repository.getOrCreateUser(uid, displayName: 'Alice'),
        throwsA(isA<StateError>()),
      );

      final event = sink.eventsOf<FirestoreErrorEvent>().single;
      expect(event.op, FirestoreOp.write);
      expect(event.collection, User.collectionName);
    });

    test('reports and forwards a failed member stream', () async {
      // Arrange: a member document the model cannot read.
      final firestore = FakeFirebaseFirestore();
      await firestore.collection(User.collectionName).doc(uid).set(
        <String, dynamic>{'displayName': null},
      );
      final repository = ThrowingUserRepository(firestore: firestore);

      // Act
      final stream = repository.streamUsersFromIds(<String>[uid]);

      // Assert: the listener still receives the error, not only the sink.
      await expectLater(stream, emitsError(isA<TypeError>()));

      final event = sink.eventsOf<FirestoreErrorEvent>().single;
      expect(event.op, FirestoreOp.list);
      expect(event.collection, User.collectionName);
    });

    test('reports and forwards a failed batched member stream', () async {
      // Arrange: the malformed document is in the second of two batches.
      final firestore = FakeFirebaseFirestore();
      final userIds = List<String>.generate(31, (index) => 'user-$index');
      await firestore.collection(User.collectionName).doc('user-30').set(
        <String, dynamic>{'displayName': null},
      );
      final repository = ThrowingUserRepository(firestore: firestore);

      // Act
      final stream = repository.streamUsersFromIds(userIds);

      // Assert: the combined stream forwards the batch error and the sink
      // records it once.
      await expectLater(stream, emitsError(isA<TypeError>()));

      final event = sink.eventsOf<FirestoreErrorEvent>().single;
      expect(event.op, FirestoreOp.list);
      expect(event.collection, User.collectionName);
    });
  });
}

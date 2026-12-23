import 'dart:convert';
import 'dart:io';

import 'package:ai_sdk_conversation/ai_sdk_conversation.dart';
import 'package:ai_sdk_flutter_ui/ai_sdk_flutter_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:showcase/demo.dart';
import 'package:showcase/trip_storage_io.dart';
import 'package:showcase/trip_store.dart';
import 'package:showcase/trips.dart';

import 'support.dart';

class _FullStorage extends MemoryTripStorage {
  @override
  Future<void> write(String id, String text) =>
      throw const FileSystemException('disk full');
}

/// A server that answers every question with one word.
MockClient _server(List<http.Request> requests) => MockClient((request) async {
  requests.add(request);
  final frames = [
    {'type': 'start', 'messageId': 'answer-${requests.length}'},
    {'type': 'text-start', 'id': 't'},
    {'type': 'text-delta', 'id': 't', 'delta': 'root = Col([Text("Yes")])'},
    {'type': 'text-end', 'id': 't'},
    {'type': 'finish'},
  ];
  return http.Response(
    '${[for (final frame in frames) 'data: ${jsonEncode(frame)}\n\n'].join()}'
    'data: [DONE]\n\n',
    200,
    headers: {
      'content-type': 'text/event-stream',
      'x-vercel-ai-ui-message-stream': 'v1',
    },
  );
});

/// Storage that the browser blocks.
class _BlockedStorage extends MemoryTripStorage {
  @override
  Future<List<String>> readAll() => throw UnsupportedError('blocked');
}

/// Storage that has no room for one trip.
class _PickyStorage extends MemoryTripStorage {
  String? refused;

  @override
  Future<void> write(String id, String text) async {
    if (id == refused) throw const FileSystemException('disk full');
    await super.write(id, text);
  }
}

/// Storage whose writes take a moment.
class _SlowStorage extends MemoryTripStorage {
  @override
  Future<void> write(String id, String text) async {
    await Future<void>.delayed(const Duration(milliseconds: 20));
    await super.write(id, text);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('a trip survives a restart, and can go on', () async {
    final storage = MemoryTripStorage();
    final before = recordedTrips(storage: storage);
    await before.chat.sendText(planPrompt);
    await before.save();
    before.dispose();

    final after = recordedTrips(storage: storage);
    addTearDown(after.dispose);
    await after.loadSaved();
    expect(after.saved.single.title, contains('Porto'));
    after.open(after.saved.single);
    expect(after.chat.chatMessages, hasLength(2));

    await after.chat.sendText(costPrompt);
    expect(after.chat.status, ChatStatus.ready);
    expect(after.chat.chatMessages, hasLength(4));
  });

  test('the app opens with the latest trip', () async {
    final storage = MemoryTripStorage();
    final before = recordedTrips(storage: storage);
    await before.chat.sendText(planPrompt);
    before.useModel(TripModel.gemini);
    await before.chat.sendText(planPrompt);
    await before.save();
    before.dispose();

    final after = recordedTrips(storage: storage);
    addTearDown(after.dispose);
    await after.loadSaved();
    expect(after.saved, hasLength(2));
    expect(after.current.model, TripModel.gemini);
    expect(after.chat.chatMessages, hasLength(2));
  });

  test('a waiting approval survives a restart', () async {
    final storage = MemoryTripStorage();
    final before = recordedTrips(storage: storage);
    await before.chat.sendText(planPrompt);
    await before.chat.sendText(calendarPrompt);
    await before.save();
    before.dispose();

    final after = recordedTrips(storage: storage);
    addTearDown(after.dispose);
    await after.loadSaved();
    after.open(after.saved.single);
    await pumpEventQueue();
    expect(after.chat.status, ChatStatus.awaitingApproval);
    after.chat.addToolApprovalResponse(
      approvalId: after.chat.pendingApprovalRequests.single.approvalId,
      approved: true,
    );
    await pumpEventQueue(times: 500);
    final answer = after.chat.conversationController.conversation.messages.last;
    expect(
      answer.parts.whereType<ToolResultPart>().single.output,
      containsPair('added', greaterThan(0)),
    );
  });

  test('a deleted trip is gone, and undo brings it back', () async {
    final storage = MemoryTripStorage();
    final trips = recordedTrips(storage: storage);
    addTearDown(trips.dispose);
    await trips.chat.sendText(planPrompt);
    await trips.save();
    final trip = trips.saved.single;

    await trips.delete(trip);
    expect(trips.saved, isEmpty);
    expect(storage.texts, isEmpty);
    expect(trips.chat.chatMessages, isEmpty);

    await trips.undoDelete(trip);
    expect(trips.saved.single.id, trip.id);
    expect(storage.texts, hasLength(1));
  });

  test('a damaged file does not hide the other trips', () async {
    final storage = MemoryTripStorage();
    final before = recordedTrips(storage: storage);
    await before.chat.sendText(planPrompt);
    await before.save();
    before.dispose();
    storage.texts['damaged'] = '{"id": "dama';

    final after = recordedTrips(storage: storage);
    addTearDown(after.dispose);
    await after.loadSaved();
    expect(after.saved, hasLength(1));
  });

  test('a trip that cannot be saved says so', () async {
    final trips = recordedTrips(storage: _FullStorage());
    addTearDown(trips.dispose);
    await trips.chat.sendText(planPrompt);
    await trips.save();
    expect(trips.storageError, isNotNull);
  });

  test('a save may fail after the trips are disposed', () async {
    final trips = recordedTrips(storage: _FullStorage());
    await trips.chat.sendText(planPrompt);
    final saving = trips.save();
    trips.dispose();
    await saving;
  });

  test('the warning stays until the trip that failed is saved', () async {
    final storage = _PickyStorage();
    final trips = recordedTrips(storage: storage);
    addTearDown(trips.dispose);
    await trips.chat.sendText(planPrompt);
    storage.refused = trips.current.id;
    await trips.save();
    final first = trips.saved.single;
    expect(trips.storageError, isNotNull);
    expect(trips.chat.chatMessages, hasLength(2));

    trips.startNew();
    await trips.chat.sendText(planPrompt);
    await trips.save();
    expect(storage.texts, hasLength(1));
    expect(trips.storageError, isNotNull);
    expect(trips.saved, contains(first));

    // There is room again, and the next change saves both.
    storage.refused = null;
    await trips.chat.sendText(costPrompt);
    await trips.save();
    expect(storage.texts, hasLength(2));
    expect(trips.storageError, isNull);
  });

  test('closing the app tries again what could not be saved', () async {
    final storage = _PickyStorage();
    final trips = recordedTrips(storage: storage);
    addTearDown(trips.dispose);
    await trips.chat.sendText(planPrompt);
    storage.refused = trips.current.id;
    await trips.save();
    trips.startNew();
    expect(storage.texts, isEmpty);

    storage.refused = null;
    await trips.save();
    expect(storage.texts, hasLength(1));
    expect(trips.storageError, isNull);
  });

  test('a trip without the folder of the app goes on, and says so', () async {
    final trips = recordedTrips(
      storage: FileTripStorage(() => throw UnsupportedError('no folder')),
    );
    addTearDown(trips.dispose);
    await trips.loadSaved();
    expect(trips.storageError, isNotNull);
    await trips.chat.sendText(planPrompt);
    await trips.save();
    expect(trips.storageError, isNotNull);
    expect(trips.saved, hasLength(1));
    expect(trips.chat.chatMessages, hasLength(2));
  });

  test('the app starts when it may not read the storage', () async {
    final trips = recordedTrips(storage: _BlockedStorage());
    addTearDown(trips.dispose);
    await trips.loadSaved();
    // Nothing to save yet, so nothing shows that the storage works.
    await trips.save();
    expect(trips.storageError, isNotNull);
    await trips.chat.sendText(planPrompt);
    expect(trips.chat.status, ChatStatus.ready);
  });

  test('a slow save does not bring back a deleted trip', () async {
    final storage = _SlowStorage();
    final trips = recordedTrips(storage: storage);
    addTearDown(trips.dispose);
    await trips.chat.sendText(planPrompt);
    final saving = trips.save();
    await trips.delete(trips.saved.single);
    await saving;
    expect(storage.texts, isEmpty);
  });

  test('undo brings back an answer that was not saved yet', () async {
    final trips = recordedTrips();
    addTearDown(trips.dispose);
    await trips.chat.sendText(planPrompt);
    await trips.save();
    await trips.chat.sendText(costPrompt);
    final trip = trips.saved.single;
    await trips.delete(trip);
    await trips.undoDelete(trip);
    expect(trips.saved.single.conversation.messages, hasLength(4));
  });

  test('the timer does not save an answer that still arrives', () async {
    final storage = MemoryTripStorage();
    final trips = recordedTrips(storage: storage, speed: 3);
    addTearDown(trips.dispose);
    await trips.chat.sendText(planPrompt);
    // The second answer is on its way when the first one would be saved.
    final asking = trips.chat.sendText(costPrompt);
    await Future<void>.delayed(const Duration(milliseconds: 450));
    expect(trips.chat.isLoading, isTrue);
    expect(storage.texts.values.join(), isNot(contains('streaming')));
    await asking;
  });

  test('leaving a trip stops its answer, and asking again works', () async {
    final trips = recordedTrips(speed: 5);
    addTearDown(trips.dispose);
    final sending = trips.chat.sendText(planPrompt);
    while (trips.chat.status != ChatStatus.streaming) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    trips.startNew();
    await sending;
    final trip = trips.saved.single;
    expect(
      trip.conversation.messages.last.status,
      ConversationMessageStatus.interrupted,
    );

    trips.open(trip);
    await trips.askAgain();
    expect(trips.chat.status, ChatStatus.ready);
    expect(trips.chat.chatMessages, hasLength(2));
  });

  test('a second tap on "Ask again" does not ask twice', () async {
    final trips = recordedTrips(speed: 20);
    addTearDown(trips.dispose);
    final sending = trips.chat.sendText(planPrompt);
    while (trips.chat.status != ChatStatus.streaming) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    await trips.chat.stop();
    await sending;
    final first = trips.askAgain();
    await Future<void>.delayed(Duration.zero);
    await Future.wait([first, trips.askAgain()]);
    expect(trips.chat.chatMessages, hasLength(2));
  });

  test('a new trip can start right after an answer', () async {
    final trips = recordedTrips();
    addTearDown(trips.dispose);
    await trips.chat.sendText(planPrompt);
    trips.startNew();
    expect(trips.chat.chatMessages, isEmpty);
    expect(trips.saved, hasLength(1));
  });

  test('changing the model starts a new recorded trip', () async {
    final trips = recordedTrips();
    addTearDown(trips.dispose);
    await trips.chat.sendText(planPrompt);
    await trips.save();
    trips.useModel(TripModel.gemini);
    expect(trips.chat.chatMessages, isEmpty);
    expect(trips.current.model, TripModel.gemini);

    await trips.chat.sendText(planPrompt);
    final answer = trips.chat.conversationController.conversation.messages.last;
    expect('${answer.metadata['model']}', startsWith('gemini'));
    expect(trips.saved.first.model, TripModel.claude);
  });

  test('with a server, the model changes in the middle of a trip', () async {
    final requests = <http.Request>[];
    final trips = Trips(
      storage: MemoryTripStorage(),
      recordings: recordings,
      server: (url: Uri.parse('http://127.0.0.1:1/chat'), token: 'secret'),
      httpClient: _server(requests),
    );
    addTearDown(trips.dispose);
    await trips.chat.sendText('Plan a weekend in Kyoto');
    trips.useModel(TripModel.gemini);
    await trips.chat.sendText('And if it rains?');

    expect(trips.chat.chatMessages, hasLength(4));
    expect(
      [for (final request in requests) request.headers[modelHeader]],
      ['claude', 'gemini'],
    );
    expect(requests.first.headers['authorization'], 'Bearer secret');
  });

  test('a recorded trip never reaches the server', () async {
    final storage = MemoryTripStorage();
    final offline = recordedTrips(storage: storage);
    await offline.chat.sendText(planPrompt);
    await offline.save();
    offline.dispose();

    final requests = <http.Request>[];
    final online = Trips(
      storage: storage,
      recordings: recordings,
      server: (url: Uri.parse('http://127.0.0.1:1/chat'), token: 'secret'),
      replaySpeed: double.infinity,
      httpClient: _server(requests),
    );
    addTearDown(online.dispose);
    await online.loadSaved();
    online.open(online.saved.single);
    await online.chat.sendText(costPrompt);
    expect(requests, isEmpty);
    expect(online.chat.chatMessages, hasLength(4));
  });

  group('files', () {
    late Directory folder;
    late FileTripStorage storage;
    setUp(() {
      final parent = Directory.systemTemp.createTempSync('trips');
      addTearDown(() => parent.deleteSync(recursive: true));
      // Like the app's folder at the first start, it does not exist yet.
      folder = Directory('${parent.path}/new');
      storage = FileTripStorage(() async => folder);
    });
    List<String> names() => [
      for (final file in folder.listSync())
        file.path.split(Platform.pathSeparator).last,
    ];

    test('hold one trip each', () async {
      expect(await storage.readAll(), isEmpty);
      await storage.write('a', 'one');
      await storage.write('b', 'two');
      await storage.write('a', 'three');
      expect(await storage.readAll(), unorderedEquals(['three', 'two']));
      await storage.delete('a');
      expect(await storage.readAll(), ['two']);
      // Not UTF-8.
      File('${folder.path}/bad.json').writeAsBytesSync([0xff, 0xfe, 0x22]);
      expect(await storage.readAll(), ['two']);
    });

    test('keep the old trip when a write fails', () async {
      await storage.write('a', 'old');
      final draft = Directory('${folder.path}/a.json.new')..createSync();
      await expectLater(
        storage.write('a', 'new'),
        throwsA(isA<FileSystemException>()),
      );
      expect(await storage.readAll(), ['old']);
      draft.deleteSync();
      await storage.write('a', 'new');
      expect(await storage.readAll(), ['new']);
    });

    test('leave no half trip behind when a write fails', () async {
      Directory('${folder.path}/a.json/full').createSync(recursive: true);
      await expectLater(
        storage.write('a', 'new'),
        throwsA(isA<FileSystemException>()),
      );
      expect(names(), ['a.json']);
    });

    test('leave nothing of a deleted trip, also after a crash', () async {
      await storage.write('a', 'one');
      File('${folder.path}/a.json.new').writeAsStringSync('ha');
      await storage.delete('a');
      expect(names(), isEmpty);
    });

    test('remember the theme beside the trips', () async {
      expect(await storage.readTheme(), isNull);
      await storage.writeTheme('dark');
      expect(await storage.readTheme(), 'dark');
      expect(await storage.readAll(), isEmpty);
    });

    test('follow the system when the theme is damaged', () async {
      await storage.writeTheme('dark');
      // Not UTF-8.
      File('${folder.path}/theme.txt').writeAsBytesSync([0xff, 0xfe]);
      final trips = recordedTrips(storage: storage);
      addTearDown(trips.dispose);
      await trips.loadSaved();
      expect(trips.isDark, isNull);
      expect(trips.storageError, isNull);
      await trips.useDarkMode(false);
      expect(await storage.readTheme(), 'light');
    });

    test('have the latest state after quick changes', () async {
      final trips = recordedTrips(storage: storage);
      addTearDown(trips.dispose);
      await trips.chat.sendText(planPrompt);
      final first = trips.save();
      await trips.chat.sendText(costPrompt);
      await Future.wait([first, trips.save()]);
      expect(names(), ['${trips.current.id}.json']);
      final again = recordedTrips(storage: storage);
      addTearDown(again.dispose);
      await again.loadSaved();
      expect(again.chat.chatMessages, hasLength(4));

      // A trip that is deleted while it is being saved stays deleted.
      await trips.chat.sendText(planPrompt);
      final saving = trips.save();
      await trips.delete(trips.saved.single);
      await saving;
      expect(names(), isEmpty);
    });
  });
}

import 'package:ai_sdk_dart/ai_sdk_dart.dart';
import 'package:ai_sdk_dart/test.dart';
import 'package:ai_sdk_flutter_ui/ai_sdk_flutter_ui.dart';
import 'package:ai_sdk_provider/ai_sdk_provider.dart';
import 'package:flutter_test/flutter_test.dart';

import 'helpers.dart';

class Book {
  const Book(this.title, this.pages);
  final String title;
  final int? pages;

  @override
  String toString() => '$title ($pages)';
}

/// Streams [deltas] as one JSON text.
class _Deltas extends MockLanguageModelV4 {
  _Deltas(this.deltas);
  final List<String> deltas;

  @override
  Future<LanguageModelV4StreamResult> doStream(
    LanguageModelV4CallOptions options,
  ) async => LanguageModelV4StreamResult(
    stream: Stream.fromIterable([
      const StreamPartTextStart(id: '1'),
      for (final delta in deltas) StreamPartTextDelta(id: '1', delta: delta),
      const StreamPartTextEnd(id: '1'),
      const StreamPartFinish(finishReason: LanguageModelV4FinishReason.stop),
    ]),
  );
}

void main() {
  final schema = Schema<Book>(
    jsonSchema: const {'type': 'object'},
    fromJson: (json) => Book(json['title'] as String, json['pages'] as int?),
  );

  test('submit gives values of the type that the schema makes', () async {
    final seen = <Object?>{};
    Book? finished;
    final controller = ObjectStreamController<Book>(
      model: _Deltas(['{"title":"Dune","no', 'te":"abc', '","pages":412}']),
      schema: schema,
      onFinish: (value) => finished = value,
    );
    addTearDown(controller.dispose);
    controller.addListener(() => seen.add('${controller.value}'));
    await controller.submit('p');
    await pumpUntil(() => !controller.isLoading);
    expect(controller.error, isNull);
    expect('${controller.value}', 'Dune (412)');
    expect(finished, same(controller.value));
    expect(seen, containsAll(['null', 'Dune (412)']));
  });

  test('parts that the schema cannot convert yet are left out', () async {
    final controller = ObjectStreamController<Book>(
      model: _Deltas([
        '{"pages":412,"language":"en",',
        '"note":"no title until the end",',
        '"title":"Dune"}',
      ]),
      schema: schema,
    );
    addTearDown(controller.dispose);
    final errors = <Object?>[];
    controller.addListener(() => errors.add(controller.error));
    await controller.submit('p');
    await pumpUntil(() => !controller.isLoading);
    expect('${controller.value}', 'Dune (412)');
    expect(errors, everyElement(isNull));
  });

  test('a schema that changes the JSON still gives the last value', () async {
    List<String>? finished;
    final controller = ObjectStreamController<List<String>>(
      model: _Deltas(['{"tags":["b",', '"a"]}']),
      schema: Schema(
        jsonSchema: const {'type': 'object'},
        fromJson: (json) => (json['tags'] as List).cast<String>()..sort(),
      ),
      onFinish: (value) => finished = value,
    );
    addTearDown(controller.dispose);
    await controller.submit('p');
    await pumpUntil(() => !controller.isLoading);
    expect(controller.error, isNull);
    expect(controller.value, ['a', 'b']);
    expect(finished, ['a', 'b']);
  });

  test('an answer that the schema refuses is an error', () async {
    Object? failed;
    final controller = ObjectStreamController<Book>(
      model: _Deltas(['{"title":5}']),
      schema: schema,
      onError: (error) => failed = error,
    );
    addTearDown(controller.dispose);
    await controller.submit('p');
    await pumpUntil(() => !controller.isLoading);
    expect(controller.value, isNull);
    expect(controller.error, isA<AiNoObjectGeneratedError>());
    expect(failed, same(controller.error));
  });

  test('a map stays the JSON of the model, as before', () async {
    final controller = ObjectStreamController<Map<String, dynamic>>(
      model: _Deltas(['{"title":"Dune"}']),
      schema: Schema(
        jsonSchema: const {'type': 'object'},
        fromJson: (json) => {'converted': json['title']},
      ),
    );
    addTearDown(controller.dispose);
    await controller.submit('p');
    await pumpUntil(() => !controller.isLoading);
    expect(controller.value, {'title': 'Dune'});
  });

  test('stop ends a typed run', () async {
    final controller = ObjectStreamController<Book>(
      model: _Deltas(['{"title":"Dune"}']),
      schema: schema,
      onFinish: (_) => fail('A stopped run does not finish.'),
    );
    addTearDown(controller.dispose);
    await controller.submit('p');
    await controller.stop();
    expect(controller.isLoading, isFalse);
    expect(controller.error, isNull);
  });
}

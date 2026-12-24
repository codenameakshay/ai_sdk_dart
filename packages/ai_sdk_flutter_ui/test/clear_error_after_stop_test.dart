import 'package:ai_sdk_dart/ai_sdk_dart.dart';
import 'package:ai_sdk_dart/test.dart';
import 'package:ai_sdk_flutter_ui/ai_sdk_flutter_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import 'helpers.dart';

void main() {
  test('clearError removes an error that stop left', () async {
    final chat = ChatController();
    addTearDown(chat.dispose);
    await chat.sendMessage(
      agent: ToolLoopAgent(
        model: MockLanguageModelV4(doStreamError: StateError('no network')),
      ),
      text: 'go',
    );
    await pumpUntil(() => chat.status == ChatStatus.error);
    await chat.stop();
    expect(chat.status, ChatStatus.ready);
    expect(chat.error, isNotNull);

    var heard = 0;
    chat.statusListenable.addListener(() => heard++);
    chat.clearError();
    expect(chat.error, isNull);
    expect(chat.status, ChatStatus.ready);
    expect(heard, 1);

    chat.clearError();
    expect(heard, 1, reason: 'Without an error, nothing changes.');
  });
}

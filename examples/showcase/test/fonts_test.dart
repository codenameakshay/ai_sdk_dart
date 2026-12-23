import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:showcase/program_panel.dart';

import 'support.dart';

/// The characters that [font] can draw, from its table `cmap`.
Set<int> _characters(File font) {
  final data = ByteData.sublistView(font.readAsBytesSync());
  final found = <int>{};
  final tables = data.getUint16(4);
  final cmap = [
    for (var i = 0; i < tables; i++)
      if (data.getUint32(12 + 16 * i) == 0x636d6170) // cmap
        data.getUint32(12 + 16 * i + 8),
  ].single;
  for (var i = 0; i < data.getUint16(cmap + 2); i++) {
    final at = cmap + data.getUint32(cmap + 4 + 8 * i + 4);
    switch (data.getUint16(at)) {
      case 4:
        final size = data.getUint16(at + 6);
        for (var s = 0; s < size; s += 2) {
          final start = data.getUint16(at + 16 + size + s);
          final end = data.getUint16(at + 14 + s);
          for (var c = start; c <= end && c != 0xffff; c++) {
            found.add(c);
          }
        }
      case 12:
        for (var g = 0; g < data.getUint32(at + 12); g++) {
          final group = at + 16 + 12 * g;
          for (
            var c = data.getUint32(group);
            c <= data.getUint32(group + 4);
            c++
          ) {
            found.add(c);
          }
        }
    }
  }
  return found;
}

void main() {
  testWidgets('a program uses the symbol fonts of the theme', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(fontFamilyFallback: const ['Symbols']),
        home: const Material(
          child: ProgramView(program: 'root = Text("≈")', isStreaming: false),
        ),
      ),
    );
    final text = tester.widget<SelectableText>(find.byType(SelectableText));
    expect(text.style!.fontFamilyFallback, contains('Symbols'));
  });

  // The web app has no other fonts: it would load them from Google, or show a
  // box where it can't.
  test('the bundled fonts have every character of the stored answers', () {
    final known = {
      for (final file in Directory('$appFolder/assets/fonts').listSync())
        if (file is File && file.path.endsWith('.ttf')) ..._characters(file),
    };
    expect(known, containsAll('Aé€≈'.runes));

    final missing = <String, String>{};
    for (final folder in ['recordings', 'live_test']) {
      for (final file in Directory(
        '$appFolder/assets/$folder',
      ).listSync(recursive: true).whereType<File>()) {
        final unescaped = file.readAsStringSync().replaceAllMapped(
          RegExp(r'\\u([0-9a-fA-F]{4})'),
          (match) => String.fromCharCode(int.parse(match[1]!, radix: 16)),
        );
        final lacking = unescaped.runes.toSet().where(
          // Line ends, and the signs that only join or style an emoji.
          (c) => c >= 0x20 && c != 0x200d && c != 0xfe0f && !known.contains(c),
        );
        if (lacking.isNotEmpty) {
          missing[file.path] = String.fromCharCodes(lacking);
        }
      }
    }
    expect(missing, isEmpty);
  });
}

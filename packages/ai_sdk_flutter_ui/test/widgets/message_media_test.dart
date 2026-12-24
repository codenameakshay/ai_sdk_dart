import 'dart:convert';
import 'dart:typed_data';

import 'package:ai_sdk_flutter_ui/ai_sdk_flutter_ui.dart';
import 'package:ai_sdk_provider/ai_sdk_provider.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

Widget _wrap(Widget child) => MaterialApp(home: Scaffold(body: child));

// A valid 1x1 transparent PNG.
const _pngBase64 =
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==';

void main() {
  group('MessageImage', () {
    test('raw url mapping requires an explicit host provider', () {
      expect(
        () => imageProviderFor(
          DataContentUrl(Uri.parse('https://example.com/a.png')),
        ),
        throwsUnsupportedError,
      );
    });

    test('provider-owned data requires a host image provider', () {
      expect(
        () => imageProviderFor(
          const DataContentProviderReference(namespace: 'mock', id: 'image-1'),
        ),
        throwsUnsupportedError,
      );
    });

    testWidgets('renders byte data via a MemoryImage', (tester) async {
      final bytes = base64Decode(_pngBase64);
      await tester.pumpWidget(
        _wrap(
          MessageImage(
            image: LanguageModelV4ImagePart(image: DataContentBytes(bytes)),
          ),
        ),
      );

      final image = tester.widget<Image>(find.byType(Image));
      expect(image.image, isA<MemoryImage>());
    });

    testWidgets('renders base64 data via a MemoryImage', (tester) async {
      await tester.pumpWidget(
        _wrap(
          const MessageImage(
            image: LanguageModelV4ImagePart(
              image: DataContentBase64(_pngBase64),
            ),
          ),
        ),
      );

      final image = tester.widget<Image>(find.byType(Image));
      expect(image.image, isA<MemoryImage>());
    });

    for (final (description, data) in <(String, LanguageModelV4DataContent)>[
      (
        'provider references',
        const DataContentProviderReference(namespace: 'mock', id: 'image-1'),
      ),
      ('malformed base64', const DataContentBase64('%%%')),
    ]) {
      testWidgets('$description show an accessible placeholder', (
        tester,
      ) async {
        await tester.pumpWidget(
          _wrap(MessageImage(image: LanguageModelV4ImagePart(image: data))),
        );

        expect(find.byType(Image), findsNothing);
        expect(find.byIcon(Icons.broken_image_outlined), findsOneWidget);
        expect(find.bySemanticsLabel('Image failed to load'), findsOneWidget);
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('blocks url data unless the host opts in', (tester) async {
      await tester.pumpWidget(
        _wrap(
          MessageImage(
            image: LanguageModelV4ImagePart(
              image: DataContentUrl(Uri.parse('https://example.com/a.png')),
            ),
          ),
        ),
      );

      expect(find.byType(Image), findsNothing);
      expect(find.byIcon(Icons.broken_image_outlined), findsOneWidget);
      expect(find.bySemanticsLabel('Remote image blocked'), findsOneWidget);
    });

    testWidgets('uses the host provider for trusted url data', (tester) async {
      await tester.pumpWidget(
        _wrap(
          MessageImage(
            image: LanguageModelV4ImagePart(
              image: DataContentUrl(Uri.parse('https://example.com/a.png')),
            ),
            remoteImageProviderBuilder: (url) => NetworkImage(url.toString()),
          ),
        ),
      );

      final image = tester.widget<Image>(find.byType(Image));
      expect(image.image, isA<NetworkImage>());
    });

    testWidgets('falls back to a placeholder when the image fails to decode', (
      tester,
    ) async {
      await tester.runAsync(() async {
        await tester.pumpWidget(
          _wrap(
            MessageImage(
              image: LanguageModelV4ImagePart(
                image: DataContentBytes(Uint8List.fromList(const [1, 2, 3, 4])),
              ),
            ),
          ),
        );
        // Let the (failing) decode complete.
        await Future<void>.delayed(const Duration(milliseconds: 50));
      });
      await tester.pump();

      expect(find.byIcon(Icons.broken_image_outlined), findsOneWidget);
    });
  });

  group('MessageAttachment', () {
    testWidgets('renders the filename when present', (tester) async {
      await tester.pumpWidget(
        _wrap(
          MessageAttachment(
            file: LanguageModelV4FilePart(
              data: DataContentUrl(Uri.parse('https://example.com/r.pdf')),
              mediaType: 'application/pdf',
              filename: 'report.pdf',
            ),
          ),
        ),
      );

      expect(find.text('report.pdf'), findsOneWidget);
    });

    testWidgets('falls back to the media type when there is no filename', (
      tester,
    ) async {
      await tester.pumpWidget(
        _wrap(
          MessageAttachment(
            file: LanguageModelV4FilePart(
              data: DataContentUrl(Uri.parse('https://example.com/r.pdf')),
              mediaType: 'application/pdf',
            ),
          ),
        ),
      );

      expect(find.textContaining('application/pdf'), findsOneWidget);
    });

    testWidgets('chooses icons from the attachment media type', (tester) async {
      for (final entry in {
        'image/png': Icons.image_outlined,
        'audio/mpeg': Icons.audiotrack_outlined,
        'video/mp4': Icons.movie_outlined,
        'application/pdf': Icons.picture_as_pdf_outlined,
        'application/octet-stream': Icons.insert_drive_file_outlined,
      }.entries) {
        await tester.pumpWidget(
          _wrap(
            MessageAttachment(
              file: LanguageModelV4FilePart(
                data: DataContentUrl(Uri.parse('https://example.com/file')),
                mediaType: entry.key,
              ),
            ),
          ),
        );
        expect(find.byIcon(entry.value), findsOneWidget, reason: entry.key);
      }
    });

    testWidgets('renders reasoning files with their media type', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      await tester.pumpWidget(
        _wrap(
          const MessageReasoningFileAttachment(
            file: LanguageModelV4ReasoningFilePart(
              data: DataContentBase64(''),
              mediaType: 'application/pdf',
            ),
          ),
        ),
      );

      expect(find.text('application/pdf'), findsOneWidget);
      expect(find.bySemanticsLabel('Reasoning attachment'), findsOneWidget);
      expect(
        tester
            .getSemantics(find.byType(MessageReasoningFileAttachment))
            .getSemanticsData()
            .value,
        'application/pdf',
      );
      semantics.dispose();
    });

    testWidgets('fires onTap when tapped', (tester) async {
      var tapped = false;
      await tester.pumpWidget(
        _wrap(
          MessageAttachment(
            file: LanguageModelV4FilePart(
              data: DataContentUrl(Uri.parse('https://example.com/r.pdf')),
              mediaType: 'application/pdf',
              filename: 'report.pdf',
            ),
            onTap: () => tapped = true,
          ),
        ),
      );

      await tester.tap(find.text('report.pdf'));
      expect(tapped, isTrue);
    });

    testWidgets('exposes accessible labels for images and attachments', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();

      await tester.pumpWidget(
        _wrap(
          Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const MessageImage(
                image: LanguageModelV4ImagePart(
                  image: DataContentBase64(_pngBase64),
                  mediaType: 'image/png',
                ),
              ),
              MessageAttachment(
                file: LanguageModelV4FilePart(
                  data: DataContentUrl(Uri.parse('https://example.com/r.pdf')),
                  mediaType: 'application/pdf',
                  filename: 'report.pdf',
                ),
                onTap: () {},
              ),
            ],
          ),
        ),
      );

      final imageNode = tester
          .getSemantics(find.byType(MessageImage))
          .getSemanticsData();
      final attachmentNode = tester
          .getSemantics(find.byType(MessageAttachment))
          .getSemanticsData();
      expect(imageNode.label, 'Attached image, image/png');
      expect(attachmentNode.label, 'Attachment: report.pdf');
      expect(attachmentNode.value, 'application/pdf');
      semantics.dispose();
    });

    testWidgets(
      'attachments wrap instead of overflowing under large text or long names',
      (tester) async {
        await tester.pumpWidget(
          MaterialApp(
            home: MediaQuery(
              data: const MediaQueryData(
                size: Size(320, 600),
                textScaler: TextScaler.linear(2.0),
              ),
              child: Scaffold(
                body: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      MessageAttachment(
                        file: LanguageModelV4FilePart(
                          data: DataContentUrl(
                            Uri.parse('https://example.com/report.pdf'),
                          ),
                          mediaType: 'application/pdf',
                          filename:
                              'quarterly-financial-report-2026-final-revised.pdf',
                        ),
                      ),
                      const SizedBox(height: 8),
                      const MessageReasoningFileAttachment(
                        file: LanguageModelV4ReasoningFilePart(
                          data: DataContentBase64(''),
                          mediaType:
                              'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
        expect(tester.takeException(), isNull);
      },
    );
  });
}

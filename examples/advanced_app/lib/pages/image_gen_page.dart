import 'dart:typed_data';

import 'package:ai_sdk_dart/ai_sdk_dart.dart';
import 'package:ai_sdk_openai/ai_sdk_openai.dart';
import 'package:material_ui/material_ui.dart';

import '../config.dart';
import '../media_error.dart';

const _modelId = 'gpt-image-2.6-flare';

/// Image generation via [generateImage] with OpenAI.
class ImageGenPage extends StatefulWidget {
  const ImageGenPage({super.key});

  @override
  State<ImageGenPage> createState() => _ImageGenPageState();
}

class _ImageGenPageState extends State<ImageGenPage> {
  late final _openAi = OpenAIProvider(apiKey: openAiApiKey);
  CancellationToken? _cancellation;
  final _promptController = TextEditingController();
  bool _loading = false;
  Uint8List? _imageBytes;
  String? _error;
  String? _emptyMessage;

  Future<void> _generate() async {
    if (_loading) return;
    if (openAiApiKey.isEmpty) {
      setState(() {
        _error = 'Set OPENAI_API_KEY to use image generation.';
      });
      return;
    }

    final prompt = _promptController.text.trim();
    if (prompt.isEmpty) return;

    setState(() {
      _loading = true;
      _error = null;
      _emptyMessage = null;
      _imageBytes = null;
    });

    final cancellation = CancellationToken();
    _cancellation = cancellation;
    try {
      final result = await generateImage(
        model: _openAi.image(_modelId),
        prompt: prompt,
        timeout: mediaRequestTimeout,
        abortSignal: cancellation,
      );
      if (!mounted || cancellation.isCancelled) return;
      setState(() {
        _imageBytes = result.image.bytes;
        _loading = false;
      });
    } on AiNoImageGeneratedError {
      if (!mounted || cancellation.isCancelled) return;
      setState(() {
        _emptyMessage =
            'The model returned an empty response — no image was '
            'generated. (Image generation may be unavailable for this '
            'API key.)';
        _loading = false;
      });
    } catch (e) {
      if (!mounted || cancellation.isCancelled) return;
      setState(() {
        _error = mediaErrorMessage(
          e,
          modelId: _modelId,
          unavailableAdvice:
              'Pick a current image model from '
              'developers.openai.com/api/docs/models and change it in '
              'image_gen_page.dart.',
        );
        _loading = false;
      });
    } finally {
      if (identical(_cancellation, cancellation)) _cancellation = null;
    }
  }

  @override
  void dispose() {
    _cancellation?.cancel();
    _openAi.dispose();
    _promptController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return Scaffold(
      appBar: AppBar(title: const Text('Image Generation')),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Generate images with $_modelId (OpenAI).',
              style: textTheme.bodySmall?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 16),
            TextField(
              controller: _promptController,
              maxLines: 3,
              decoration: InputDecoration(
                labelText: 'Prompt',
                hintText: 'A futuristic city at sunset…',
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
                alignLabelWithHint: true,
              ),
            ),
            const SizedBox(height: 12),
            FilledButton.icon(
              onPressed: _loading ? null : _generate,
              icon: _loading
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.image),
              label: Text(_loading ? 'Generating…' : 'Generate'),
            ),
            if (_imageBytes != null) ...[
              const SizedBox(height: 24),
              Text('Result', style: textTheme.titleMedium),
              const SizedBox(height: 8),
              ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: Image.memory(_imageBytes!, fit: BoxFit.contain),
              ),
            ],
            if (_emptyMessage != null) ...[
              const SizedBox(height: 16),
              Card(
                color: scheme.surfaceContainerHighest,
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(
                        Icons.image_not_supported_outlined,
                        color: scheme.onSurfaceVariant,
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          _emptyMessage!,
                          style: textTheme.bodyMedium?.copyWith(
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
            if (_error != null) ...[
              const SizedBox(height: 16),
              Card(
                color: scheme.errorContainer,
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Text(
                    _error!,
                    style: TextStyle(color: scheme.onErrorContainer),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

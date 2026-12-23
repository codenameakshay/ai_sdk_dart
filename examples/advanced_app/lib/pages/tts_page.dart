import 'package:ai_sdk_dart/ai_sdk_dart.dart';
import 'package:ai_sdk_openai/ai_sdk_openai.dart';
import 'package:audioplayers/audioplayers.dart';
import 'package:material_ui/material_ui.dart';

import '../config.dart';
import '../media_error.dart';

/// Text-to-speech via [generateSpeech] and an OpenAI-style speech server.
///
/// OpenAI shuts down its hosted text-to-speech models on January 6, 2027, so
/// the page needs a model from the build settings in `config.dart`.
class TtsPage extends StatefulWidget {
  const TtsPage({super.key, this.modelId = speechModel});

  /// Speech model to call. When it is empty, the page explains how to set one.
  final String modelId;

  @override
  State<TtsPage> createState() => _TtsPageState();
}

class _TtsPageState extends State<TtsPage> {
  static const _serverSettings =
      'SPEECH_BASE_URL, SPEECH_API_KEY, SPEECH_MODEL and SPEECH_VOICE to '
      'use a server with the same API, such as Groq. The app README has the '
      'full command.';
  static const _setupAdvice = 'Set $_serverSettings';

  late final _server = resolveSpeechServerConfig();
  late final _speech = OpenAIProvider(
    apiKey: _server.apiKey,
    baseUrl: _server.baseUrl,
  );
  CancellationToken? _cancellation;
  final _textController = TextEditingController(
    text: 'Hello! This is a sample of text-to-speech from the AI SDK.',
  );
  bool _loading = false;
  String? _error;
  final _player = AudioPlayer();

  String get _modelId => widget.modelId.trim();

  Future<void> _speak() async {
    if (_loading) return;
    if (_server.baseUrl == null && _server.apiKey.isEmpty) {
      setState(
        () => _error = 'Set OPENAI_API_KEY to use TTS. Or set $_serverSettings',
      );
      return;
    }
    if (_modelId.isEmpty) {
      setState(() => _error = 'No speech model is set. $_setupAdvice');
      return;
    }

    final text = _textController.text.trim();
    if (text.isEmpty) return;

    setState(() {
      _loading = true;
      _error = null;
    });

    final cancellation = CancellationToken();
    _cancellation = cancellation;
    try {
      final result = await generateSpeech(
        model: _speech.speech(_modelId),
        text: text,
        voice: speechVoice,
        timeout: mediaRequestTimeout,
        abortSignal: cancellation,
      );
      if (!mounted || cancellation.isCancelled) return;
      await _player.stop();
      if (!mounted || cancellation.isCancelled) return;
      await _player.play(BytesSource(result.audio, mimeType: result.mediaType));
      if (!mounted || cancellation.isCancelled) return;
      setState(() => _loading = false);
    } catch (e) {
      if (!mounted || cancellation.isCancelled) return;
      setState(() {
        _error = mediaErrorMessage(
          e,
          modelId: _modelId,
          unavailableAdvice: _server.baseUrl == null
              ? 'OpenAI shuts down its text-to-speech models on January 6, '
                    '2027. $_setupAdvice'
              : 'Check the model id supported by your speech server. '
                    '$_setupAdvice',
        );
        _loading = false;
      });
    } finally {
      if (identical(_cancellation, cancellation)) _cancellation = null;
    }
  }

  Future<void> _stop() async {
    await _player.stop();
  }

  @override
  void dispose() {
    _cancellation?.cancel();
    _speech.dispose();
    _textController.dispose();
    _player.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return Scaffold(
      appBar: AppBar(title: const Text('Text-to-Speech')),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              _modelId.isEmpty
                  ? 'Convert text to speech. This demo needs a speech server.'
                  : 'Convert text to speech with $_modelId.',
              style: textTheme.bodySmall?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 16),
            if (_modelId.isEmpty) ...[
              Card(
                color: scheme.surfaceContainerHighest,
                margin: EdgeInsets.zero,
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Text(
                    'OpenAI shuts down its text-to-speech models on January 6, '
                    '2027. The replacement needs the Realtime API, which this '
                    'demo does not use. $_setupAdvice',
                    style: textTheme.bodyMedium?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 16),
            ],
            TextField(
              controller: _textController,
              maxLines: 4,
              decoration: InputDecoration(
                labelText: 'Text',
                hintText: 'Enter text to speak…',
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
                alignLabelWithHint: true,
              ),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                FilledButton.icon(
                  onPressed: _loading ? null : _speak,
                  icon: _loading
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.record_voice_over),
                  label: Text(_loading ? 'Generating…' : 'Speak'),
                ),
                const SizedBox(width: 12),
                OutlinedButton.icon(
                  onPressed: _stop,
                  icon: const Icon(Icons.stop),
                  label: const Text('Stop'),
                ),
              ],
            ),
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

import 'dart:io';
import 'dart:typed_data';

import 'package:ai_sdk_dart/ai_sdk_dart.dart';
import 'package:ai_sdk_openai/ai_sdk_openai.dart';
import 'package:material_ui/material_ui.dart';
import 'package:record/record.dart';

import '../config.dart';
import '../media_error.dart';

const _modelId = 'gpt-transcribe';

/// Speech-to-text via [transcribe] with OpenAI.
class SttPage extends StatefulWidget {
  const SttPage({super.key});

  @override
  State<SttPage> createState() => _SttPageState();
}

class _SttPageState extends State<SttPage> {
  final _recorder = AudioRecorder();
  final _provider = OpenAIProvider(apiKey: openAiApiKey);
  CancellationToken? _abortSignal;
  bool _recording = false;
  bool _loading = false;
  bool _recorderBusy = false;
  String? _transcription;
  String? _error;

  Future<void> _toggleRecord() async {
    if (_loading || _recorderBusy) return;
    if (openAiApiKey.isEmpty) {
      setState(() => _error = 'Set OPENAI_API_KEY to use STT.');
      return;
    }

    if (_recording) {
      _recorderBusy = true;
      final String? path;
      try {
        path = await _recorder.stop();
      } catch (_) {
        if (!mounted) return;
        setState(() {
          _recording = false;
          _error = 'Could not stop the recording. Try again.';
        });
        return;
      } finally {
        _recorderBusy = false;
      }
      if (!mounted) return;
      if (path == null) {
        setState(() {
          _recording = false;
          _error = 'No audio was recorded. Try again.';
        });
        return;
      }
      setState(() {
        _recording = false;
        _loading = true;
        _error = null;
      });

      final abortSignal = _abortSignal = CancellationToken();
      try {
        final bytes = await _readFile(path);
        if (!mounted || abortSignal.isCancelled) return;
        final result = await transcribe(
          model: _provider.transcription(_modelId),
          audio: bytes,
          audioMediaType: 'audio/mp4',
          timeout: mediaRequestTimeout,
          abortSignal: abortSignal,
        );
        if (!mounted || abortSignal.isCancelled) return;
        setState(() {
          _transcription = result.text;
          _loading = false;
        });
      } catch (e) {
        if (!mounted || abortSignal.isCancelled) return;
        setState(() {
          _error = mediaErrorMessage(
            e,
            modelId: _modelId,
            unavailableAdvice:
                'Pick a current transcription model from '
                'developers.openai.com/api/docs/models and change it in '
                'stt_page.dart.',
          );
          _loading = false;
        });
      } finally {
        if (identical(_abortSignal, abortSignal)) _abortSignal = null;
      }
    } else {
      _recorderBusy = true;
      try {
        final hasPermission = await _recorder.hasPermission();
        if (!mounted) return;
        if (hasPermission) {
          final tempDir = Directory.systemTemp;
          final path =
              '${tempDir.path}/recording_${DateTime.now().millisecondsSinceEpoch}.m4a';
          await _recorder.start(const RecordConfig(), path: path);
          if (!mounted) return;
          setState(() {
            _recording = true;
            _error = null;
            _transcription = null;
          });
        } else {
          setState(() => _error = 'Microphone permission denied.');
        }
      } catch (_) {
        if (!mounted) return;
        setState(() {
          _recording = false;
          _error = 'Could not start recording. Check microphone access.';
        });
      } finally {
        _recorderBusy = false;
      }
    }
  }

  Future<Uint8List> _readFile(String path) async {
    return File(path).readAsBytes();
  }

  @override
  void dispose() {
    _abortSignal?.cancel();
    _provider.dispose();
    _recorder.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return Scaffold(
      appBar: AppBar(title: const Text('Speech-to-Text')),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Record audio and transcribe it with $_modelId (OpenAI).',
              style: textTheme.bodySmall?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 24),
            Center(
              child: FilledButton.icon(
                onPressed: _loading ? null : _toggleRecord,
                icon: _recording
                    ? const Icon(Icons.stop)
                    : _loading
                    ? const SizedBox(
                        width: 24,
                        height: 24,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.mic),
                label: Text(
                  _recording
                      ? 'Stop & Transcribe'
                      : _loading
                      ? 'Transcribing…'
                      : 'Start Recording',
                ),
                style: FilledButton.styleFrom(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 32,
                    vertical: 16,
                  ),
                ),
              ),
            ),
            if (_transcription != null) ...[
              const SizedBox(height: 24),
              Text('Transcription', style: textTheme.titleMedium),
              const SizedBox(height: 8),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: scheme.surfaceContainerHigh,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(
                  _transcription!,
                  style: textTheme.bodyMedium?.copyWith(height: 1.6),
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

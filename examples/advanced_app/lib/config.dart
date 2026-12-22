/// API keys injected at build time via --dart-define.
///
/// Pass keys when running or building:
///
///   fvm flutter run --dart-define=OPENAI_API_KEY=sk-... \
///     --dart-define=ANTHROPIC_API_KEY=sk-ant-... \
///     --dart-define=GOOGLE_API_KEY=...
///
/// Do not ship long-lived provider secrets this way. For production, prefer a
/// trusted proxy or backend-minted short-lived credentials.
const String openAiApiKey = String.fromEnvironment('OPENAI_API_KEY');
const String anthropicApiKey = String.fromEnvironment('ANTHROPIC_API_KEY');
const String googleApiKey = String.fromEnvironment('GOOGLE_API_KEY');

/// Speech server for the Text-to-Speech page.
///
/// OpenAI shuts down every hosted text-to-speech model on January 6, 2027, so
/// the page has no default model. Any server with OpenAI's `/audio/speech`
/// endpoint works. For example, with Groq:
///
///   fvm flutter run \
///     --dart-define=SPEECH_BASE_URL=https://api.groq.com/openai/v1 \
///     --dart-define=SPEECH_API_KEY=gsk_... \
///     --dart-define=SPEECH_MODEL=canopylabs/orpheus-v1-english \
///     --dart-define=SPEECH_VOICE=troy
///
/// Without `SPEECH_BASE_URL`, requests go to OpenAI with `OPENAI_API_KEY`.
const String speechBaseUrl = String.fromEnvironment('SPEECH_BASE_URL');
const String speechApiKey = String.fromEnvironment('SPEECH_API_KEY');
const String speechModel = String.fromEnvironment('SPEECH_MODEL');
const String speechVoice = String.fromEnvironment(
  'SPEECH_VOICE',
  defaultValue: 'alloy',
);

/// Resolves the speech server endpoint and API key so each key stays on its
/// own server: `OPENAI_API_KEY` is never sent to `SPEECH_BASE_URL`, and
/// `SPEECH_API_KEY` is never sent to OpenAI when `SPEECH_BASE_URL` is empty.
({String apiKey, String? baseUrl}) resolveSpeechServerConfig({
  String baseUrl = speechBaseUrl,
  String apiKey = speechApiKey,
  String openAiKey = openAiApiKey,
}) {
  final trimmedUrl = baseUrl.trim();
  if (trimmedUrl.isEmpty) {
    return (apiKey: openAiKey, baseUrl: null);
  }
  return (apiKey: apiKey, baseUrl: trimmedUrl);
}

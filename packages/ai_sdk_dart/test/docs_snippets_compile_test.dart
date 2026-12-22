import 'dart:io';

import 'package:ai_sdk_anthropic/ai_sdk_anthropic.dart';
import 'package:ai_sdk_dart/ai_sdk_dart.dart';
import 'package:ai_sdk_google/ai_sdk_google.dart';
import 'package:ai_sdk_openai/ai_sdk_openai.dart';
import 'package:test/test.dart';

void main() {
  test('root and package README snippets compile', () {
    Future<void> quickStart() async {
      final apiKey = Platform.environment['OPENAI_API_KEY'] ?? 'test-key';
      final provider = OpenAIProvider(apiKey: apiKey);
      final result = await generateText(
        model: provider.responses('gpt-6-luna'),
        prompt: 'Say hello from AI SDK Dart!',
      );
      print(result.text);
    }

    Future<void> streaming() async {
      final result = await streamText(
        model: openai.responses('gpt-6-luna'),
        prompt: 'Count from 1 to 5.',
      );
      await for (final chunk in result.textStream) {
        stdout.write(chunk);
      }
    }

    Future<void> structuredOutput() async {
      final result = await generateText<Map<String, dynamic>>(
        model: openai.responses('gpt-6-luna'),
        prompt: 'Return the capital and currency of Japan as JSON.',
        output: Output.object(
          schema: Schema<Map<String, dynamic>>(
            jsonSchema: const {
              'type': 'object',
              'properties': {
                'capital': {'type': 'string'},
                'currency': {'type': 'string'},
              },
            },
            fromJson: (json) => json,
          ),
        ),
      );
      print(result.output);
    }

    Future<void> tools() async {
      final result = await generateText(
        model: openai.responses('gpt-6-luna'),
        prompt: 'What is the weather in Paris?',
        maxSteps: 5,
        tools: {
          'getWeather': tool<Map<String, dynamic>, String>(
            description: 'Get current weather for a city.',
            inputSchema: Schema<Map<String, dynamic>>(
              jsonSchema: const {
                'type': 'object',
                'properties': {
                  'city': {'type': 'string'},
                },
              },
              fromJson: (json) => json,
            ),
            execute: (input, _) async => 'Sunny, 18C in ${input['city']}',
          ),
        },
      );
      print(result.text);
    }

    expect([quickStart, streaming, structuredOutput, tools], hasLength(4));
  });

  test('anthropic README and example snippets compile', () {
    Future<void> streaming() async {
      final result = await streamText(
        model: anthropic('claude-haiku-5-5'),
        prompt: 'Write a haiku about Dart.',
      );
      await for (final chunk in result.textStream) {
        stdout.write(chunk);
      }
    }

    Future<void> thinkingOptions() async {
      final result = await generateText(
        model: anthropic('claude-haiku-5-5'),
        prompt: 'Prove that sqrt(2) is irrational.',
        providerOptions: {
          'anthropic': {
            'thinking': {'type': 'adaptive', 'display': 'summarized'},
            'effort': 'high',
          },
        },
      );
      print(result.reasoningText);
      final fast = await generateText(
        model: anthropic('claude-haiku-5-5'),
        prompt: 'What is 2 + 2?',
        providerOptions: {
          'anthropic': AnthropicThinkingOptions(speed: 'fast').toMap(),
        },
      );
      print(fast.text);
    }

    Future<void> cachedThinking() async {
      final result = await generateText(
        model: anthropic('claude-haiku-5-5'),
        prompt: 'Solve step by step: if 3x + 5 = 20, what is x?',
        providerOptions: {
          'anthropic': AnthropicLanguageModelOptions(
            thinking: AnthropicThinkingOptions(adaptive: true),
            effort: 'high',
            cacheControl: AnthropicCacheControlOptions(ttl: '5m'),
          ).toMap(),
        },
      );
      print(result.text);
    }

    Future<void> defaultSettingsSnippet() async {
      final model = wrapLanguageModel(
        model: anthropic('claude-haiku-5-5'),
        middleware: defaultSettingsMiddleware(maxOutputTokens: 4096),
      );
      final result = await generateText(
        model: model,
        prompt: 'Summarise the Dart language in three bullet points.',
      );
      print(result.text);
    }

    expect([
      streaming,
      thinkingOptions,
      cachedThinking,
      defaultSettingsSnippet,
    ], hasLength(4));
  });

  test('google README and example snippets compile', () {
    Future<void> streaming() async {
      final result = await streamText(
        model: google('gemini-3.5-flash-lite'),
        prompt: 'Tell me about the history of the internet.',
      );
      await for (final chunk in result.textStream) {
        stdout.write(chunk);
      }
    }

    Future<void> structuredOutput() async {
      final result = await generateText<Map<String, dynamic>>(
        model: google('gemini-3.5-flash-lite'),
        prompt: 'Return the capital and timezone of Japan as JSON.',
        output: Output.object(
          schema: Schema<Map<String, dynamic>>(
            jsonSchema: const {
              'type': 'object',
              'properties': {
                'capital': {'type': 'string'},
                'timezone': {'type': 'string'},
              },
            },
            fromJson: (json) => json,
          ),
        ),
      );
      print(result.output);
    }

    Future<void> customProviderSnippet() async {
      final provider = GoogleGenerativeAIProvider(
        apiKey: Platform.environment['GOOGLE_API_KEY'] ?? 'test-key',
      );
      final result = await generateText(
        model: provider('gemini-3.5-flash-lite'),
        prompt: 'Hello!',
      );
      print(result.text);
    }

    Future<void> speechSnippet() async {
      final speech = await generateSpeech(
        model: google.speech('gemini-3.8-flash-lite-tts'),
        text: 'Have a wonderful day!',
      );
      await File('speech.wav').writeAsBytes(speech.audio);
    }

    expect([
      streaming,
      structuredOutput,
      customProviderSnippet,
      speechSnippet,
    ], hasLength(4));
  });

  test('openai README and example snippets compile', () {
    Future<void> streaming() async {
      final result = await streamText(
        model: openai.responses('gpt-6-luna'),
        prompt: 'Tell me a joke.',
      );
      await for (final chunk in result.textStream) {
        stdout.write(chunk);
      }
    }

    Future<void> imageGeneration() async {
      final result = await generateImage(
        model: openai.image('gpt-image-2.6-flare'),
        prompt: 'A futuristic city at sunset.',
      );
      print(result.images.length);
    }

    Future<void> speechServer() async {
      final server = OpenAIProvider(
        apiKey: Platform.environment['GROQ_API_KEY'],
        baseUrl: 'https://api.groq.com/openai/v1',
      );
      final result = await generateSpeech(
        model: server.speech('canopylabs/orpheus-v1-english'),
        text: 'Hello from AI SDK Dart!',
        voice: 'troy',
        format: 'wav',
      );
      await File('output.wav').writeAsBytes(result.audio);
    }

    Future<void> reasoningOptions() async {
      final result = await generateText(
        model: openai.responses('gpt-6-luna'),
        prompt: 'Solve the Tower of Hanoi for 4 disks.',
        providerOptions: {
          'openai': OpenAILanguageModelOptions(
            reasoningEffort: 'high',
            reasoningSummary: 'detailed',
          ).toMap(),
        },
      );
      print(result.text);
    }

    Future<void> providerRegistrySnippet() async {
      final registry = createProviderRegistry({
        'openai': RegistrableProvider(
          languageModelFactory: openai.responses,
          embeddingModelFactory: openai.embedding,
        ),
      });
      final model = registry.languageModel('openai:gpt-6-luna');
      final result = await generateText(model: model, prompt: 'Hello!');
      print(result.text);
    }

    expect([
      streaming,
      imageGeneration,
      speechServer,
      reasoningOptions,
      providerRegistrySnippet,
    ], hasLength(5));
  });
}

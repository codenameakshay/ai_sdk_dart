# Provider canaries

The canary harness runs this repository's own packages against the real
provider APIs and says what works. It has two modes:

- The default mode is offline. It validates configuration and lists the
  providers that have both required environment variables without making a
  network request.
- `--live` sends requests to each configured provider and fails if any check
  does not pass. This costs money.

Ordinary tests never need a key. `dart test tool/canaries` runs the harness
against fakes.

## Live results

All runs used commit `a82ca21` on 2026-12-22 at 21:39 UTC, with Dart 3.14.4 on
macOS. "Passed" means that the check ran live on that model and
passed. A dash means that the check did not run on that model.

| Check | `claude-haiku-5-5` | `claude-sonnet-5-6` | `gemini-3.5-flash-lite` | `gemini-3.8-flash` |
| --- | --- | --- | --- | --- |
| `text`, without a system prompt | Passed | – | Passed | – |
| `stream`, with a system prompt | Passed | Passed | Passed | Passed |
| `structured-output` | Passed | – | Passed | – |
| `tool-loop` | Passed | Passed | Passed | Passed |
| `stream-tool-loop` | Passed | Passed | Passed | Passed |
| `stream-no-argument-tool` | Passed | Passed | Passed | Passed |
| `reasoning-replay` | Passed | Passed | Passed | Passed |
| `cancel-stream` | Passed | – | Passed | – |
| `unknown-model` | Passed | – | Passed | – |

| Check | Model | Result |
| --- | --- | --- |
| `embeddings` | `gemini-embedding-2` | Passed |
| `speech`, WAV output | `gemini-3.8-flash-lite-tts` | Passed |

Earlier runs on the same day found two problems, and the commit above has the
fixes for both:

- A streamed call to a tool without arguments failed on `claude-haiku-5-5`. The
  Anthropic adapter gave the tool an empty string instead of an empty object.
  Version 3.1.0 has this bug.
- `reasoning-replay` failed on both Claude models because of its prompt, not the
  SDK. The question was too easy, so the models did not think and there was no
  signature to replay. With the next prompt, `claude-haiku-5-5` passed twice and
  then once answered without calling the tool. The prompt now asks for the tool
  directly.

A model can still answer in an unexpected way. If a check fails once, read its
message and run it again before you look for a bug.

**Not live-tested:**

- OpenAI, Azure OpenAI, Cohere, Groq, Mistral and Ollama. Their tests use fakes
  and recorded wire formats.
- Every Claude and Gemini model that the tables do not name.
- Anything that no check covers, such as image and file input, provider-hosted
  tools, prompt caching, tool approvals, and speech formats other than WAV.

A result says what worked on that day. Providers change their models and rules
without a release of this repository.

## What each check proves

| Check | What must happen |
| --- | --- |
| `text` | `generateText` with only a prompt returns the expected word, a normal finish reason and token usage. |
| `stream` | `streamText` sends more than one chunk, the text follows the system prompt, and it equals the final text. |
| `structured-output` | `Output.object` returns the right numbers from a sentence, in a nested schema. |
| `tool-loop` | `generateText` calls two tools in order. The second needs the result of the first, and the answer has a value that only the tools know. |
| `stream-tool-loop` | The same with `streamText`. |
| `stream-no-argument-tool` | A streamed call to a tool without arguments runs, and the model answers with its result. |
| `reasoning-replay` | `streamText` reasons and calls a tool. The history goes through a JSON string, and `generateText` continues from it, then answers a follow-up question. Every signature must be in the replayed request, and the provider must accept it. |
| `cancel-stream` | A `CancellationToken` stops a stream after its first text, and the result ends with `AiOperationCancelledError`. |
| `unknown-model` | A model ID that does not exist gives an `AiApiCallError` with status 400 or 404 and a message that names the model. |
| `embeddings` | `embedMany` puts two similar sentences closer together than two different ones. Google only. |
| `speech` | `generateSpeech` returns a WAV file that is 1 to 15 seconds long and not silent. Google only. |

`reasoning-replay` uses the portable `reasoning` setting. OpenAI also gets the
native `reasoningSummary` option, because it returns no reasoning without it.

`cancel-stream` proves what the caller sees. It does not prove that the
provider stopped generating, or stopped charging.

`reasoning-replay` fails if the model returns no signature, because the replay
would then prove nothing. Models that adapt their thinking can skip it for an
easy question.

## Configuration

A live run needs an API key and an explicit model ID for each provider:

| Provider | API key | Model ID |
| --- | --- | --- |
| OpenAI Responses | `OPENAI_API_KEY` | `OPENAI_CANARY_MODEL` |
| Anthropic | `ANTHROPIC_API_KEY` | `ANTHROPIC_CANARY_MODEL` |
| Google | `GOOGLE_API_KEY` | `GOOGLE_CANARY_MODEL` |

Google has two optional variables, `GOOGLE_CANARY_EMBEDDING_MODEL` and
`GOOGLE_CANARY_SPEECH_MODEL`. Without them, `embeddings` and `speech` report
`NOT RUN`, which is not a failure.

The harness does not select a "latest" model or keep a list of allowed ones.

## Local runs

Use FVM to resolve the repository's pinned Flutter 3.50.4/Dart toolchain:

```bash
fvm dart analyze tool/canaries
fvm dart test tool/canaries
fvm dart run tool/canaries/provider_canaries.dart
```

The last command is the offline configuration check. For a live run, put the
key in a file outside the repository that holds only the key, and pass it to
that one process:

```bash
ANTHROPIC_API_KEY="$(tr -d '\n' < path/to/key-file)" \
ANTHROPIC_CANARY_MODEL=claude-haiku-5-5 \
fvm dart run tool/canaries/provider_canaries.dart --live
```

To repeat every Google check in the tables:

```bash
GOOGLE_API_KEY="$(tr -d '\n' < path/to/key-file)" \
GOOGLE_CANARY_MODEL=gemini-3.5-flash-lite \
GOOGLE_CANARY_EMBEDDING_MODEL=gemini-embedding-2 \
GOOGLE_CANARY_SPEECH_MODEL=gemini-3.8-flash-lite-tts \
fvm dart run tool/canaries/provider_canaries.dart --live
```

`--checks` runs only the named checks. The two larger models ran with:

```bash
--live --checks=stream,tool-loop,stream-tool-loop,stream-no-argument-tool,reasoning-replay
```

## Output

Each check prints one line, and a failed check does not stop the next one:

```text
PASS check=tool-loop detail="steps=3" provider=anthropic model=claude-haiku-5-5 elapsedMs=2910 requests=3 requestsWithoutUsage=0 inputTokens=1679 outputTokens=96 reasoningTokens=0
FAIL check=text error=AiApiCallError status=400 type=invalid_request_error message="..." provider=...
```

A `TOTAL` line adds up the requests and tokens, so that you can work out the
cost from the provider's price list. `outputTokens` includes `reasoningTokens`.
`requestsWithoutUsage` counts the requests that reported no tokens: cancelled
streams, errors, speech, and Google embeddings. They can still cost money.

The command exits with 1 if a check fails or if no check ran.

A failure line has the error type, the HTTP status, and the provider's error
type, code and message. It leaves out the URL, headers, response body and
cause. Every line has the value of each `*_API_KEY` variable removed, also when
it is URL-, JSON- or base64-encoded, and anything else that looks like an
OpenAI, Anthropic or Google key. The provider's message and the model's answer
to these fixed prompts can appear in the output.

Each request is limited to 4,096 output tokens, except in `embeddings` and
`speech`, and is not retried. A call to the model stops after two minutes, with
all its steps.

## GitHub Actions

The `Provider canaries` workflow supports a manual dispatch and a weekly
scheduled run. Manual runs require `run_canaries` and an explicit model ID for
each provider secret that is available. Scheduled runs are disabled unless the
repository variable `AI_SDK_ENABLE_SCHEDULED_CANARIES` is exactly `true`.

When scheduled runs are enabled, model IDs come from the repository variables
`OPENAI_CANARY_MODEL`, `ANTHROPIC_CANARY_MODEL`, and `GOOGLE_CANARY_MODEL`.
The workflow reads the matching API keys from repository secrets. A scheduled
run with no complete key/model pair reports `NOT RUN` and fails, so enabling the
schedule cannot silently claim a qualification result. When the repository
variable is not `true`, the scheduled job is skipped.

For `embeddings` and `speech`, set the repository variables
`GOOGLE_CANARY_EMBEDDING_MODEL` and `GOOGLE_CANARY_SPEECH_MODEL`. Manual runs use
them too. The workflow uses the pinned Flutter 3.50.4 toolchain and the
same analysis and `--live` command shown above. The live results on this page
come from a local run, not from this workflow.

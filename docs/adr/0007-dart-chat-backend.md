# ADR 0007: Chat backend in Dart

Status: accepted for 3.3.0

ADR 0002 left the UI-message stream protocol to "a new, separate decision". ADR 0006
decided how a Dart client reads it. This one decides how a Dart server writes it.

## Decision

A new package, `ai_sdk_server`, turns a `StreamTextResult` into a UI-message stream
response. It depends on the core and on no web framework. `dart:io` support is a separate
library, so the core also compiles where `dart:io` is missing.

### Protocol

Version `v1` of the `x-vercel-ai-ui-message-stream` protocol, as `ui-message-chunks.ts`
defines it in `ai` 7.0.111. The tests also run against 7.1.18, the release of
2026-12-23.

| | |
|---|---|
| Sent | `start`, `finish`, `start-step`, `finish-step`, `text-*`, `reasoning-*`, `tool-input-start/delta/available`, `tool-output-available/error/denied`, `tool-approval-request`, `source-url`, `source-document`, `file`, `reasoning-file`, `custom`, `message-metadata`, `error`, `abort`, `[DONE]`, comments as keep-alive |
| Not sent | `data-*`, `reset-step`, `tool-input-error` (a call with unreadable input is sent with the input `{}` and an error result), `tool-approval-response` (the client has it already) |
| New in 7.1.18, not sent | `citations` on `text-end`, `inputEncoding` on `tool-input-start`, `inputSchemaInput` on approval requests, `filename` on `file`, `steering-message`, `runningToolResults` and `lateToolCallIds` on `finish-step`, the finish reason `interrupted` |

All additions of 7.1.18 are optional, so a 7.0.111 stream stays valid.

The protocol allows only objects under each provider name in `providerMetadata`, and the
`ai` client rejects a frame that breaks this. Some of our adapters use other shapes. The
server moves those values into its own entry, `aiSdkServer`, and puts them back when it
reads the history.

`ai_sdk_remote` does not keep `start-step`. The step number therefore also travels in
`aiSdkServer`, and the server uses it to split an assistant message into model turns.

Clients key a tool call by its id, and some providers count their ids from zero in every
answer. A repeated id gets a new name on the wire, such as `call_0#2`. The provider's own
id travels signed in `aiSdkServer`, and the model reads that one.

### Trust model

The client holds the history and sends all of it with each request. It is untrusted. The
server signs what only it may say, with HMAC-SHA256 under a secret that every instance
shares. The signatures travel in provider metadata, which both clients return.

- A signature covers a label for the kind of part, a format version, the user id, the chat
  id if the client sends one, the content, and the provider metadata. The fields are a JSON
  array, so their borders are unambiguous.
- It covers a canonical form: sorted keys, and every number as a double. A JavaScript
  client turns `1.0` into `1`, moves integer-like keys, and rounds integers beyond 2^53.
  When that would change what the model reads or what a tool receives, the exact JSON text
  travels next to the value, signed as well.
- A value that no client can return, such as one with the key `__proto__`, is sent as text
  if it is a tool result. Otherwise the run fails with an error on the server.
- A tool part, provider item or assistant file without a valid signature is a 400. So is a
  part whose signature does not match. Unsigned reasoning is dropped: a stopped thought is
  the honest case, and no provider accepts it. Reasoning from a provider that signs
  nothing is kept, because our own signature covers its text.
- A `system` message is a 400. Provider options on a user part are ignored.

**Approvals.** The approval id is `<issue time>.<instance>.<signature>`. The signature binds
the time, the call id, the tool and the input. It proves that this server asked this user
this question. It cannot show whether the answer was used, so that needs a store:

- `claimApproval(id)` records an id and returns false if it was there. Approvals and
  denials both use the id up. The claim comes before the tool runs, so a call runs at most
  once. An id can be deleted after `approvalLifetime`, 24 hours by default.
- Without `claimApproval`, ids stay in memory, and the id names the handler instance that
  asked. Another instance, or the same server after a restart, treats the approval as
  expired. The default can therefore refuse a good approval, and cannot run a call twice.

A used or expired approval does not end the chat. The model reads that the call did not
run, or that its outcome is unknown, and can ask again.

**Not covered:**

- Assistant text. A stopped answer never got a signature, and refusing it would break
  every chat in which the user pressed stop. It counts as user input.
- Completeness. A client can drop messages.
- Order. A signature does not cover the place of a part. A client can move or
  repeat a signed tool call with its result within a chat.
- The answer to an approval request. The request is signed, the user's yes or no is not.
  A client can report a call that it approved, and that ran, as denied. It cannot do
  that to a call that needed no approval.
- Calls with the same wire id. A client that leaves out part of the history can get a
  wire id issued again. A signature also covers the tool and the input, so only calls
  that agree in all three can trade results.
- Parts moved between two chats of the same user, when the client sends no chat id.

**URLs.** No adapter in this repository downloads a file URL; it goes to the provider. The
server does not fetch either. It accepts `data:` and `https:` from users.

### Errors

Tool errors are replaced before the model reads them, not on the way to the client. Newer
Claude models bind a thinking block to everything before it. Tested on 2026-12-23: a
conversation with thinking after a failed tool call, whose error text was replaced
afterwards, got a 400 from `claude-sonnet-5-6` ("The block is bound to a different
conversation"). The unchanged conversation was accepted. `claude-haiku-5-5` accepted both.
`ai` 7.1 stopped masking tool errors for the same reason. Masking early keeps both
properties: nobody outside the server sees the detail, and the history stays as the model
read it.

### Slow and lost clients

`streamText` cannot be paused, so output waits in a buffer with a fixed limit. Beyond it the
run is cancelled. When the client leaves, the response stream is cancelled, which cancels
the run and with it the provider request.

## What the app does

- Signs users in, and returns a stable user id.
- Keeps the secret, and gives every instance the same one.
- Provides `claimApproval` when there is more than one instance.
- Sets CORS headers, protects cookie sessions against cross-site requests, and limits use.
- Passes `turn.messages`, `turn.tools` and `turn.abortSignal` to the run. A run that ignores
  the signal fails.

## Consequences

- The secret can be changed only by keeping the old one in `previousSecrets` as long as old
  chats matter.
- Chats that another backend started have no signatures. Those with tool calls are refused.
- The history format has a version inside the signature. A new format needs a period in
  which both are accepted.

## References

- `ai` 7.0.111 and 7.1.18: `src/ui-message-stream/ui-message-chunks.ts`,
  `src/ui/process-ui-message-stream.ts`, `src/generate-text/tool-approval-signature.ts`
- [Prefix checks on thinking blocks](https://platform.claude.com/docs/en/build-with-claude/preserved-thinking/prefix-checks),
  read 2026-12-23

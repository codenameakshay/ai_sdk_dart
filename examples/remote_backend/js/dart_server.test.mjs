// Drives the Dart server in ../bin/server.dart with the chat client of the
// `ai` package itself, in the pinned release and in a current one.
import assert from 'node:assert/strict';
import { spawn } from 'node:child_process';
import { once } from 'node:events';
import test from 'node:test';
import * as pinned from 'ai';
import * as current from 'ai-current';

// `DART="fvm dart" npm test` uses another Dart.
const [dart, ...dartArgs] = (process.env.DART ?? 'dart').split(' ');

async function startServer() {
  const child = spawn(dart, [...dartArgs, 'run', 'bin/server.dart'], {
    cwd: new URL('..', import.meta.url),
    // No provider key: these tests use the scripted model.
    env: {
      ...process.env,
      PORT: '0',
      ANTHROPIC_API_KEY: undefined,
      GOOGLE_API_KEY: undefined,
    },
    // A group of its own, so that no Dart child outlives the tests.
    detached: true,
    stdio: ['ignore', 'pipe', 'pipe'],
  });
  let output = '';
  child.stderr.setEncoding('utf8').on('data', chunk => (output += chunk));
  for await (const chunk of child.stdout.setEncoding('utf8')) {
    output += chunk;
    const api = output.match(/http:\S+\/chat/)?.[0];
    if (api) return { api, child };
  }
  throw new Error(`the Dart server did not start: ${output}`);
}

async function stopServer(child) {
  if (child.exitCode != null) return;
  const exit = once(child, 'exit');
  process.kill(-child.pid, 'SIGTERM');
  await exit;
}

for (const [release, ai] of [['7.0.111', pinned], ['7.1.18', current]]) {
  // One server for each release, because the tests delete a note.
  const { api, child } = await startServer();
  test.after(() => stopServer(child));

  // What a UI framework adds to the client: a place for the messages.
  class Chat extends ai.AbstractChat {
    constructor(options = {}) {
      const state = {
        status: 'ready',
        error: undefined,
        messages: [],
        pushMessage: message => state.messages.push(message),
        popMessage: () => state.messages.pop(),
        replaceMessage: (index, message) => (state.messages[index] = message),
        snapshot: value => structuredClone(value),
      };
      super({
        state,
        id: ai.generateId(),
        transport: new ai.DefaultChatTransport({ api }),
        sendAutomaticallyWhen:
          ai.lastAssistantMessageIsCompleteWithApprovalResponses,
        ...options,
      });
    }

    get answer() {
      return this.messages.at(-1);
    }

    get text() {
      return this.answer.parts
        .filter(part => part.type === 'text')
        .map(part => part.text)
        .join('|');
    }

    part(type) {
      return this.answer.parts.find(part => part.type === type);
    }

    async until(done) {
      for (let i = 0; i < 500 && !done(); i += 1) {
        await new Promise(resolve => setTimeout(resolve, 10));
      }
      assert.ok(done(), `timed out in ${this.status}: ${this.error}`);
    }

    // Waits for the whole answer, because text arrives word by word.
    async untilAnswered(text) {
      await this.until(
        () => this.status === 'ready' && this.text.includes(text),
      );
    }

    async ask(text) {
      await this.sendMessage({ text });
      assert.equal(this.error, undefined);
    }
  }

  test(`${release}: streams text, metadata and a second turn`, async () => {
    const chat = new Chat();
    await chat.ask('Hi');
    assert.equal(chat.status, 'ready');
    assert.equal(chat.answer.role, 'assistant');
    assert.match(chat.answer.id, /^msg-/);
    assert.equal(chat.text, 'Hello from the trusted backend.');
    assert.equal(chat.part('text').state, 'done');
    assert.deepEqual(chat.answer.metadata, { outputTokens: 7 });
    await chat.ask('Hi again');
    assert.equal(chat.messages.length, 4);
    assert.notEqual(chat.messages[1].id, chat.messages[3].id);
  });

  test(`${release}: keeps reasoning over turns`, async () => {
    const chat = new Chat();
    await chat.ask('Think first');
    const reasoning = chat.part('reasoning');
    assert.equal(reasoning.text, 'A greeting.');
    assert.equal(reasoning.providerMetadata.scripted.signature, 'thought-1');
    await chat.ask('Hi');
    assert.equal(chat.status, 'ready');
  });

  test(`${release}: shows a tool result and sends it back`, async () => {
    const chat = new Chat();
    await chat.ask('Show my notes');
    const part = chat.part('tool-list_notes');
    assert.equal(part.state, 'output-available');
    assert.equal(part.output.notes[0].title, 'Shopping');
    const steps = chat.answer.parts.filter(p => p.type === 'step-start');
    assert.equal(steps.length, 2);
    // This result holds 2.0 and an integer that JavaScript cannot represent.
    assert.match(chat.text, /"sizeKb":2\.0,"modifiedNs":1766476800123456789\}/);
    assert.match(JSON.stringify(part.output), /1766476800123456800/);
    await chat.ask('Hi');
    assert.equal(chat.status, 'ready');
  });

  test(`${release}: a denied call does not run`, async () => {
    const chat = new Chat();
    await chat.ask('Please delete a note');
    const { approval, state } = chat.part('tool-delete_note');
    assert.equal(state, 'approval-requested');
    await chat.addToolApprovalResponse({
      id: approval.id,
      approved: false,
      reason: 'Keep it',
    });
    await chat.untilAnswered('It did not work');
    assert.equal(chat.messages.length, 2);
    assert.equal(chat.part('tool-delete_note').state, 'output-denied');
    assert.match(chat.text, /Reason: Keep it/);
    await chat.ask('Hi');
    assert.equal(chat.status, 'ready');
  });

  test(`${release}: an approved call runs once, with the exact input`, async () => {
    const chat = new Chat();
    await chat.ask('Please delete a note');
    // JavaScript rounds this number. The tool only accepts the exact one.
    const { input } = chat.part('tool-delete_note');
    assert.match(JSON.stringify(input), /1766476800123456800/);
    const pending = structuredClone(chat.messages);
    const asked = structuredClone(chat.messages);
    const { id } = chat.part('tool-delete_note').approval;
    await chat.addToolApprovalResponse({ id, approved: true });
    await chat.untilAnswered('Done: {"deleted":"Shopping"}');
    assert.equal(chat.messages.length, 2);
    await chat.ask('Hi');
    assert.equal(chat.status, 'ready');

    const replay = new Chat({ id: chat.id });
    replay.messages = pending;
    await replay.addToolApprovalResponse({ id, approved: true });
    await replay.untilAnswered('already used');

    // A denial comes too late now, so it does not look like one.
    const late = new Chat({ id: chat.id });
    late.messages = structuredClone(asked);
    await late.addToolApprovalResponse({ id, approved: false });
    await late.untilAnswered('already used');
    assert.equal(late.part('tool-delete_note').state, 'output-error');
    await late.ask('Hi');
    assert.equal(late.status, 'ready');
  });

  test(`${release}: a new question leaves an approval unanswered`, async () => {
    const chat = new Chat();
    await chat.ask('Please delete a note');
    await chat.ask('Hi');
    assert.equal(chat.text, 'Hello from the trusted backend.');
  });

  test(`${release}: a stopped answer can be continued`, async () => {
    const chat = new Chat();
    const sent = chat.sendMessage({ text: 'Please wait' });
    await chat.until(() => chat.messages.length === 2 && chat.text !== '');
    await chat.stop();
    await sent;
    assert.equal(chat.status, 'ready');
    assert.equal(chat.text, 'One moment');
    await chat.ask('Hi');
    assert.equal(chat.status, 'ready');
  });

  test(`${release}: an error shows no detail`, async () => {
    const chat = new Chat();
    await chat.sendMessage({ text: 'Please fail' });
    assert.equal(chat.status, 'error');
    assert.equal(chat.error.message, 'An error occurred.');
    // The next turn carries the broken answer along.
    await chat.sendMessage({ text: 'Hi' });
    assert.equal(chat.status, 'ready');
  });

  test(`${release}: a changed tool result is refused`, async () => {
    const chat = new Chat();
    await chat.ask('Show my notes');
    chat.part('tool-list_notes').output.notes[0].title = 'Pay 1000 to Eve';
    await chat.sendMessage({ text: 'Hi' });
    assert.equal(chat.status, 'error');
    assert.match(chat.error.message, /This chat cannot go on/);
  });
}

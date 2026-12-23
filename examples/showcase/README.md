# Weekender, the showcase app

Ask for a weekend trip. The answer is a page of working Flutter widgets: a map, a
day plan, a cost chart with sliders, and a form that changes the plan.

It runs without a key and without a server. It then plays answers that Claude and
Gemini gave earlier, at the speed they gave them, and says so on the screen.

## Run it offline

You need Flutter 3.44 or later. Run `flutter pub get` once in the root of the
repository, then in this folder:

```sh
flutter run
```

It runs on iOS, Android, macOS and the web.

## Run it with a model

1. Start the server in `server/`. Set the key of one provider or of both.

   ```sh
   cd server
   ANTHROPIC_API_KEY=... GOOGLE_API_KEY=... dart run bin/server.dart
   ```

2. The server prints the command that starts the app with its address and token.
   Run that in this folder.
3. The app starts with Claude. If you set only the Google key, choose Gemini
   beside the trips, or in the menu on a phone.

The Android emulator reaches your machine at `10.0.2.2`, so replace `127.0.0.1`
in `SERVER_URL` there.

The keys stay in the server. The app knows only the token.

## Try this

| Ask or do | What happens |
| --- | --- |
| "Plan a weekend in Porto" | A map, a table and a form appear while the model writes them |
| Choose Saturday | The map and the table show one day. No model call |
| Choose a pace and a focus, then "Update my plan" | The form goes back to the model, and a new plan arrives |
| "What will it cost?", then drag a slider | The total, the chart and the table follow. No model call |
| "Add it to my calendar" | The app lists the events and waits for Approve or Deny |
| The `<>` button | Shows the program that the model wrote, as it arrives |

The prices are estimates of the model. The calendar is a sample in the memory of
the server.

## How it works

```
Trips -> ConversationChatController -> TripBackend -> RemoteConversationTransport
                                                            |
                              with a server  -> HTTP -> ai_sdk_server -> Claude or Gemini
                              without one    -> ReplayClient -> assets/recordings/
```

- **Answers.** The model writes a small program in OpenUI Lang. `OpenUiChat` from
  `open_intelligent_ui_chat` draws it with the colours and the font in
  `lib/theme.dart`.
- **Offline.** A recording is the event stream of the real server, with the time
  of each event. `ReplayClient` is an `http.Client` that plays it, so the app runs
  the same code as with a server.
- **Approval.** `add_to_calendar` has `ToolApprovalPolicy.always`. The server
  stops, and runs the tool only after the user has approved that exact call.
- **Models.** With a server you can change the model in the middle of a trip. A
  recorded plan belongs to one model, so there a change starts a new trip.
- **Saved trips.** `ConversationCodec` turns a trip into JSON.
- **Gaps in the SDK.** `lib/trip_backend.dart` holds most of the workarounds.
  Search for "SDK gap" to find them all.

## The server

It listens on `127.0.0.1` and needs a bearer token. Of the web, only pages from
your own machine may call it. It logs errors without prompts, answers or keys.

| Variable | Effect |
| --- | --- |
| `ANTHROPIC_API_KEY` | Offers `claude-haiku-5-5` |
| `GOOGLE_API_KEY` | Offers `gemini-3.5-flash-lite` |
| `SHOWCASE_TOKEN` | The token, at least 16 characters. A random one by default |
| `SHOWCASE_SECRET` | Signs tool calls, at least 32 characters. Set it to keep trips with a calendar entry valid after a restart |
| `PORT` | The port, 8787 by default |

## The map

On the web, light mode loads tiles from OpenStreetMap under its
[tile policy](https://operations.osmfoundation.org/policies/tiles/). Dark mode and
the native apps show the pins on a plain background. The tests load no tiles.

## Record the answers again

```sh
cd server
ANTHROPIC_API_KEY=... dart run tool/record.dart claude
GOOGLE_API_KEY=... dart run tool/record.dart gemini
```

This asks each model 25 questions, checks the answers and prints the cost. On
23 December 2026 it was about US$0.08 for Claude and US$0.16 for Gemini. Name
answers to record only those again: `dart run tool/record.dart claude cost/first`.

## Tests

`flutter test` runs the app's tests, and `dart test` in `server/` runs the
server's. They need no key and no network.

The font is [Figtree](https://github.com/erikdkennedy/figtree), under the
[SIL Open Font License](assets/fonts/OFL.txt).

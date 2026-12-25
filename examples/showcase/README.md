# Weekender, the showcase app

Ask for a weekend trip. The answer is a page of working Flutter widgets: a map with
the stops of each day, sliders that change a cost estimate, and a form that changes
the plan.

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
| "Plan a weekend in Porto" | A map, the stops and a form appear while the model writes them |
| Switch to Sunday | The map and the stops change. No model call |
| Choose a pace and a focus, then "Update my plan" | The form goes back to the model, and a new plan arrives |
| "What will it cost?", then drag a slider | The total and its parts follow. No model call |
| "Add it to my calendar" | The app lists the events and waits for Approve or Deny |
| The `<>` button | Shows the program that the model wrote, as it arrives |
| "More questions" on the first page, without a server | 50 other questions with the answers of both models, also the bad ones |

The prices are guesses of the model. The calendar is a sample in the memory of the
server.

## What the model decides, and what we decide

The model chooses the widgets of a page, their order and their texts. The
instructions in [`server/lib/prompt.dart`](server/lib/prompt.dart) name no layout.
They do say what a page is for and what the app needs from it:

- **The plan.** Three or four stops a day for a relaxed plan, five or six for a full
  one. One day at a time, Saturday first. The map and the stops come from the same
  list. The map is at most 260 pixels high, and its pins have no icons.
- **The form.** Two choices, with these words: Relaxed or Full, Food or Views. Its
  button sends "Update my plan". The app offers "What will it cost?" and "Add it to
  my calendar" itself.
- **The costs.** One total that follows two numbers: 1 to 6 travelers and 1 to 5
  nights, from 2 and 2. The parts add up to it, and the largest one is easy to see.
  The page has to call the prices estimates.
- **The places.** The model picks from a list of 22 public places in Porto with their
  positions from OpenStreetMap. Without the list, models invent positions.
- **The calendar.** One call with one event for each stop, and afterwards a page that
  helps to get ready.

The rest of the instructions is what `chatPromptFor` in `ai_sdk_openui` returns. It
teaches the language with an example about pasta.

A script checks each recorded answer
([`answer_checks.dart`](server/lib/answer_checks.dart)). It runs the program, moves
the controls, presses the button, adds up the costs for all 30 combinations, and
refuses text that repeats the instructions. If an answer fails, the recorder asks
again. The line below each page says how many tries it took, and the recording keeps
the reasons for each refusal. A question that never got a good answer would be left
out, and the app would say so.

| In the recordings | `claude-haiku-5-5` | `gemini-3.5-flash-lite` |
| --- | --- | --- |
| Recorded answers | 25 of 25 | 25 of 25 |
| Good on the first try | 19 | 14 |
| Refused answers in all | 26 | 20 |
| Most tries for one answer | 16 | 5 |

These numbers are for the last recording, from 23 December 2026, with one page from
25 December. We replaced two earlier recordings from 23 December.
In the first, our instructions held an example for each kind of page, and the models
repeated its prices. In the second, one question for each model never got a good answer,
so Claude had 20 answers and Gemini 24, and we found faults on pages that the script had
passed. We then fixed the packages, made the script stricter and recorded everything again.

Claude needed the 16 tries for the page after "Approve" on the first plan. It kept
adding buttons that the app has no answer for, such as "Plan another weekend in
Porto". A page may repeat at most four words in a row from the instructions, apart
from "Add it to my calendar" and "want to change the plan". Three of the refusals were
for the second one, before the script allowed it.

We also looked at every page, but we neither edited an answer nor picked one by hand.
So the pages still have flaws:

- Gemini has five pages for "Deny". Three of them say that the plan is on the page too,
  and it is not.
- Claude's page after "Approve" on the first plan offers to change the pace "above".
  The form is on the page before it.
- On Gemini's first cost page, the label of the total touches the price.

One more flawed page is gone: Claude's cost page for the full plan with views
called it "the Relaxed plan". On 25 December 2026 the script learned to find that fault
and the one on Gemini's "Deny" pages, and we asked for these four pages again. Claude's
new page was good on the first try, like the one before it. Gemini gave no good page, so
its old ones are still there. Its refused answers of that day aren't in the table.

"More questions" is different: a separate test asked each model 50 questions with the
default instructions, in two runs on 23 December 2026. The first run showed faults in our
packages, and we fixed them before the second. The app has the second run:

| Answers that passed the automatic checks | Claude | Gemini |
| --- | --- | --- |
| Second run, after the fixes: in the app | 48 of 50 | 33 of 50 |
| First run, before them | 50 of 50 | 29 of 50 |

Both runs had the same questions, so don't add the numbers up. A difference of a few
answers can be chance: the models write a new answer each time.

Within a run, nothing was asked again or left out. The files in `assets/live_test/raw/`
are the unchanged results. The checks look for mistakes in the program, so a page can pass
them and still be wrong. The test measured when the first and the last word came, so the
app spreads the text evenly between the two.

## How it works

```
Trips -> ConversationChatController -> RemoteConversationBackend -> RemoteConversationTransport
                                                                      |
                                        with a server  -> HTTP -> ai_sdk_server -> Claude or Gemini
                                        without one    -> ReplayClient -> assets/recordings/
```

- **Answers.** The model writes a small program in OpenUI Lang. `OpenUiChat` from
  `open_intelligent_ui_chat` draws it with the colors and the font in
  `lib/theme.dart`.
- **Offline.** A recording is the event stream of the real server, with the time
  of each event. `ReplayClient` is an `http.Client` that plays it, so the app runs
  the same code as with a server.
- **Approval.** `add_to_calendar` has `ToolApprovalPolicy.always`. The server
  stops, and runs the tool only after the user has approved that exact call.
- **Models.** With a server you can change the model in the middle of a trip. A
  recorded plan belongs to one model, so there a change starts a new trip.
- **Saved trips.** `ConversationCodec` turns a trip into JSON. The app saves it on the
  device: in the storage of the browser, or as a file in the app's own folder, which
  `path_provider` finds. If saving fails, the app says so. It tries again with the next
  change, and when you leave the app. Android and iOS can include these files in the
  user's own backup, as they do unless an app opts out.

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

In light mode, the map loads tiles from OpenStreetMap under its
[tile policy](https://operations.osmfoundation.org/policies/tiles/). If you build your
own app from this one, put its name into `userAgent` in `lib/theme.dart`. Dark mode
shows the pins on a plain background, because OpenStreetMap has no dark tiles. The
tests load no tiles.

## Record the answers again

```sh
cd server
ANTHROPIC_API_KEY=... dart run tool/record.dart claude
GOOGLE_API_KEY=... dart run tool/record.dart gemini
```

This asks each model 25 questions, up to three times each, and prints the reason for
each refusal and the cost. A calendar question can come more often: each approval
counts once, so a bad answer after it needs a new question. The file is written after
every answer. If the recorder stops halfway, go on with `missing`. On 23 December 2026 a
full run cost about US$0.06 for Claude and US$0.18 for Gemini, and the answers that were
still missing cost a few cents more. To ask for less:

| Command | What it records |
| --- | --- |
| `... record.dart claude cost/first` | Only the answers that you name, and those that build on them |
| `... record.dart claude missing` | Only what has no good answer yet. The count of tries goes on |
| `... record.dart claude --out=/tmp/try.json plan` | A trial in another file. It also prints the refused pages |

Then look at the pages yourself. The script can't tell whether a page is useful or
looks good.

## Tests

`flutter test` runs the app's tests, and `dart test` in `server/` runs the
server's. They need no key and no network.

## Fonts

The font is [Figtree](https://github.com/erikdkennedy/figtree). A browser has no fonts
for the few symbols and emoji of the stored answers that Figtree lacks, so small parts
of [Noto](https://fonts.google.com/noto) come with the app. If a new recording needs
another symbol, `test/fonts_test.dart` names it. All of them are under the SIL Open
Font License: [Figtree](assets/fonts/OFL.txt), [Noto](assets/fonts/OFL-Noto.txt).

# Validating programs outside Dart

A server can check every OpenUI program before it forwards it to a client, in any language. It needs
three things from this package: the library as a JSON spec, the report format below, and the
conformance vectors that prove its validator gives the same reports as the Dart one.

## 1. Export the spec

```sh
dart run ai_sdk_openui:openui spec intelligent-ui > spec.json   # the built-in library
dart run ai_sdk_openui:openui spec spec.json > spec.json.new     # canonicalise an existing file
```

`openui spec` prints canonical JSON: object keys sorted, arrays in their own order, two-space indents
and a final newline. The members of a JSON Schema `properties` object are the one exception: they keep
their order, because that order is the positional order of a component's or call's arguments. The same
library always gives the same bytes, so a regenerated `spec.json` diffs only when the library changes.

A library with host components cannot be loaded by the CLI. Print its spec from a one-file script; the
bytes are the same as `openui spec` would print:

```dart
import 'dart:io';

import 'package:ai_sdk_openui/ai_sdk_openui.dart';
import 'package:my_app/ui_library.dart'; // your OpenUiLibrary

void main() => stdout.write(canonicalJson(myLibrary.toSpec()));
```

What a validator reads from the spec:

- `root`: the root component name.
- `schema.$defs.<Component>`: the component's params. `properties` in order are the positional
  arguments; `required` lists the required ones.
- `"x-openui-bound": true` on a schema: a bound-only value (see below). It can sit on a param or on any
  object field or list item inside one.
- `schema.actions.<Name>.params` and `schema.functions.<Name>.params`: library `@Action` and
  `@Function` params, in the same form.
- Restricted action slots (section 4): a param whose schema is a step shape, or a union of
  step shapes, takes only those steps.
- `policy` (optional): the caps below. Policy flags on `openui spec` write it
  (`--max-nodes=24 --max-depth=8 --max-string=280 --unknown=fail --allow-actions=ToAssistant,Pay`).
  `openui validate` applies a spec's `policy`, with its own flags taking precedence key by key.

## 2. The policy

`ValidationPolicy.toJson()` and `ValidationPolicy.fromJson()` use this form. Every key is optional.

| Key | Value | Issue when exceeded |
| --- | --- | --- |
| `maxNodes` | integer | `too-many-nodes` |
| `maxDepth` | integer, the root is depth 1 | `too-deep` |
| `maxStringLength` | integer, in UTF-16 code units | `string-too-long` |
| `unknownComponents` | `"drop"` (default) or `"fail"` | `unknown-component` is a warning or an error |
| `allowedActions` | names of built-in steps and library actions | `action-not-allowed` |

A loop inside a loop builds a component for each pair of items, and three loops one for each triple, so a short program
can build millions. `validate` does not run the loops. Give the same policy to the session or the chat in your app: past
`maxNodes` it shows no page and reports `too-many-nodes`. Without it, a page still has a fixed limit, which is only there
to keep the app alive: about a million short components. An action whose own values reach a limit does not
run: it sends nothing, and the errors of the session say why.

### Allowed actions

With `allowedActions`, two things in a program are an `action-not-allowed` error.

**A call** of a built-in step or a library action that is not in the list, wherever it stands: `@OpenUrl(...)`, `@Pay(...)`.

**A `type` field** that names a step, or that the program computes. A control also runs an action that is written as
data, such as `{type: "open_url", url: "..."}`. Data can reach a control in many ways, so it does not matter where the
object stands or what the program does with it. There are two such types: `open_url` is `OpenUrl`, and
`continue_conversation` is `ToAssistant`. When both are in the list, the rule does not apply.

A `type` field is:

- the entry `type` of an object. The key is its text after the escapes of a string, and `$type` is the key `type`. When
  an object has the key twice, the last one counts;
- the argument for a param named `type` of a component, a function or an action;
- the argument after the one for a param named `setField`, as in `@Update(list, "id", 1, "type", value)`, when the
  argument for `setField` is the text `"type"` or is not a literal.

What a Query or Mutation sends to its tool (`tool`, `args`, `refresh`) is not checked. The defaults of a Query are.

Both rules read what can run: the root with all that it refers to, the defaults of the `$variables`, and every Query and
Mutation. A statement that the root does not reach is not read. In a component of the tree, an argument that another
error drops is not read either, and nor is a component that such an error drops: the report has that other error.

The value of the field decides:

1. A string: an error when it is the type of a step that is not in the list. Any other string is fine, so data such as
   `{type: "hotel"}` is not affected.
2. A number, true, false or null: fine.
3. A ternary `a ? b : c`: fine when `b` and `c` are both fine by these rules. `a` does not count.
4. Anything else is computed, a list or an object included, and is an error. A program has many ways to build the name
   of a step, also from text that is not in it: the result of a Query, a bound record, what a user types. So
   `{type: $filter}` and `{type: row.kind}` are errors, and `{type: $on ? "hotel" : "food"}` is fine.

Rule 4 has one exception: the `type` param of a component, as in `Chart($kind, rows)`. This argument is in no object
until the program reads the props of an element. So it is an error only in a program that can read them, which is one
where any of these is true:

- it has the member `props`: `.props`, also written `."props"` or `.$props`;
- a string in it has the text `props`, after its escapes. This is any string, also the text of a `Text`;
- it has a computed key. A computed key is an index that is not a literal (`rows[$i]`), or an argument that is not a
  literal for a param of a function or an action whose name ends in `field` or `key`, in any case.

For this, the program is again what can run, and here all arguments of a Query or Mutation count.

**What a validator cannot see.** It reads only the program. It does not see an action that arrives later: from a Query or
a Mutation, a bound record, saved state, or a function of the library. It also does not report:

- a control without an action, or with an object without a `type` (or with a null, false, 0 or empty one). Both send the
  label of the control to the assistant, and such an object sends its `context` field with it;
- an object with another `type`, such as `{type: "hotel"}`, as the action of a control. The host gets an event of that
  type, which it ignores unless it handles such a type itself.

The Dart `OpenUiSession` checks every step again when it runs, with the same list, and refuses what is not in it. Give it
the same policy. A refused step is a `runtime-error` in the errors of the session, with the message
`Action @OpenUrl is not allowed`. Another client needs a check of its own at that place.

**What to validate.** The whole text, when it is complete, before any part of it reaches a client. While a text streams,
each prefix is another program, and a session runs the controls of a prefix. So a later statement can replace one that a
user has clicked already. For an edit, validate the merged program (`mergeStatements`) and not the patch: a patch
replaces statements by name and has no root of its own.

**A text with marker lines.** A client reads a text that has lines such as `]]>openui:content` as a stored message, not
as one program. Its program is the body of the last `]]>openui:content` section, or the text before the first marker
when there is none, without a `]]>openui:scripts` section. A `]]>openui:context` section after it is saved state: JSON,
whose first object gives the `$variables` their values. A marker counts wherever its line is, also inside a string of
the program. The split is lang-core's `parseMessage`, which this package has under the same name, and the scripts
section is read as react-lang reads it.

So a text that contains `]]>` gets extra checks, after the check of the whole text:

1. For every policy, when the program that the client reads differs from the whole text, that program is validated like
   any text. Every non-warning issue that is not already there with the same fields is added after the other issues.
2. With `allowedActions`, in the context when it is JSON, each object with a `type` field is checked by the rules above.
   Its issue has the `statementId` `context`, no `component`, and the path of the object in the JSON, such as `/0/$go`.
   Each entry of an `__openui_actions` object whose `phase` is `"pending"` or `"unknown"` and whose `attempt` is a finite
   non-negative number is checked against `allowedActions` too; one whose `name` is not in the list adds an
   `action-not-allowed` issue at `<path>/__openui_actions/<key>`.

`ok` follows all issues. `stats` and warnings are those of the whole text. A validator that cannot split a stored
message can refuse every text with a `]]>openui:` line, when its model does not write such lines.

The list is about actions. These are not actions, and the list does not stop them:

- a component that acts by itself: `Link` and `Markdown` open their links, `Code` has a button that copies its text, and
  `YouTube` opens the page of its video where it cannot play in place;
- a Query, which calls its tool when the program loads, without a click. A program can call every tool that the session
  has, with the arguments it likes;
- a `$binding`, which writes its `$variable` when the user changes the control. This needs no `Set`.

## 3. Bound-only values

A program reads host data through bound records (`BoundRecord('order', json)` is `$order`). A value
marked bound-only takes only a path into a bound record: `$order.total`, `$order.items[0]`, an alias
statement that is such a path, or an `@Each` item over one. An index in a path must be a literal or a
bound path itself. Anything else is a `bound-only` error: a literal, arithmetic, a ternary, a function
call, a computed index such as `$order[$k]` (it lets the program pick the field), a `$variable` the
program declares, or an `@Each` item over a literal list. A program cannot shadow a record: when `$order` is bound, a program
declaration of `$order` is ignored.

Inside an object or list written out in the program, each bound-only field or item is checked on its
own and reported at its own path (`/payment/amount`, `/ids/0`). A container that holds bound-only
parts must be written out, be null, or be a bound path itself. A computed container (state, a
ternary, a call) is a `bound-only` error at the container's path, because its fields cannot be checked.

For `anyOf` and `oneOf`, bound-only constraints apply to every alternative compatible with the
literal's JSON type. An alternative of another type does not constrain that literal. When alternatives
overlap, their bound-only constraints all apply; an unrestricted alternative cannot erase one. A
computed value has no known literal type, so every alternative is checked. Null remains allowed here;
required/null validation is separate.

### Record schemas

A validator can also know the shape of each record: a JSON Schema per `$name`
(`library.validate(program, boundSchemas: {r'$order': schema})`, `openui validate --bound-schemas=<file>`
with a JSON object of the same form). A name with a schema counts as bound. Then every bound path that is
the value of a component prop or a library function or action param, or of an object field or list item
written out inside one, bound-only or not, is checked (built-in `@` functions are not):

- It must exist in the schema, or it is an `unknown-bound-path` error. A field exists when `properties`
  lists it or `additionalProperties` is a schema or `true`; an array has numeric indexes and `length`; a
  string has `length`. A bound index (`$order.items[$order.pick]`) matches any item or field.
  An `@Each` item reads the schema of the source's `items`.
- Its JSON type (`integer` counts as `number`; `anyOf`/`oneOf` join their options) must share a type with
  the prop's schema, or it is a `type-mismatch` error. A schema without `type` matches anything.

A record without a schema is not checked beyond section 3.

## 4. Action slots

A step shape is an object schema whose `type` property is a `const`. `Steps` and `S.actionRef` emit one
into `$defs` for each step a slot lists. The const names the step:

| `type` const | Step |
| --- | --- |
| `continue_conversation` | `@ToAssistant` |
| `open_url` | `@OpenUrl` |
| `set` | `@Set` |
| `reset` | `@Reset` |
| `run` | `@Run` (no schema of `Steps` lists it) |
| any other value | the library action of that name, such as `@Copy` |

A param whose schema is a step shape, or a union of step shapes (a `{"type": "null"}` option is
ignored), is a restricted slot. Each step given to it must be one it lists. The generic `ActionExpression`
slot (`actionSchema`) takes any step, and so does a union with an option that is no step shape, such as a
string or a component.

A slot refers to a step shape with a `$ref` into `$defs`. Follow it for every definition that is a step
shape and no component, also when the library has no action of that name: the slot then lists that name,
and no step of the library has it.

A validator reports the steps that are written out: the step itself, every step in `Action([...])`, and the
steps of both branches of a ternary. One that is not in the list is a `type-mismatch` error at the param's
path, and the prop is dropped, or the element when the param is required.

It does not report a step that it cannot be sure of, or does not see:

- in a value that the program computes: a `$variable`, a field such as `row.action`, a function call, `a && b`, or an
  `Action(...)` whose argument is not a list that is written out;
- in an action that is written as data, such as `{type: "open_url", url: "..."}`;
- in a slot inside an object or a list, such as the `action` of each of a param's `items`.

The Dart `OpenUiSession` checks each step again when it runs, in all of these places. The steps of a plan run in
order. A step that the slot does not list does not run, nor does the rest of its plan, and the errors of the session
have a `runtime-error` that names the step and the list. A plan with a library action that the host handles is then
saved as failed at that step. Another client needs a check of its own at that place. This needs no policy; with
`allowedActions`, a step has to be in both lists.

The session finds the slot of an action from the schema of its param:

- An item of a list has the schema in `items`. A field of an object has the one in `properties`, or else the one in
  `additionalProperties`.
- A list where the schema takes no list, as `@Each` inside a list gives, is read as its items: each has the schema of
  that place.
- In a union (`anyOf` or `oneOf`), each option that can hold the value gives a schema: an option of another JSON type, a
  component, or an object that has no such field gives none. Two or more make a union, so a slot in it takes the steps
  of all of them. When one of them can be anything, the action is in no restricted slot.

An action object runs under its `type`, as the table reads it. One without a `type` is `@ToAssistant`. One whose `type`
is a library action does not run at all. In `{steps: [...]}` and in `Action([...])`, only `open_url` with a string
`url` and `continue_conversation` objects are steps.

A control without an action has no step to check. When it sends its label to the assistant, as a Button without an
action does, no slot refuses that.

## 5. The report

`ValidationReport.toJson()`, which `openui validate` prints:

```json
{
  "ok": false,
  "issues": [
    {
      "code": "bound-only",
      "severity": "error",
      "message": "field \"/amount\" accepts only a path into a host-bound $variable, such as $order.total",
      "statementId": "root",
      "component": "Out",
      "path": "/amount"
    }
  ],
  "stats": {"nodes": 1, "depth": 1, "statements": 1}
}
```

This is a stable contract: codes, field names, severity values and path syntax change only in a major
version. A minor version can add codes; treat an unknown code with `"severity": "error"` as an error.

- `ok` is true when the program has a root and no issue has severity `error`.
- `severity` is `"error"` or `"warning"`.
- `message` is for people. It is not part of the contract and the vectors do not state it.
- `statementId` is the statement the issue is in, when there is one.
- `component` is the component or call the issue is about. For `action-not-allowed` it is the
  component whose prop holds the action or the object.
- `path` is omitted when empty. It starts at the statement: `/<param>` and then `/<field>` or
  `/<index>` for each step into an object or list. A component written as its own statement starts a
  new path, and its `statementId` names that statement.
- `stats.nodes` counts components, `stats.depth` is the deepest nesting (the root is 1) and
  `stats.statements` counts statements.

| Code | Severity | Meaning |
| --- | --- | --- |
| `missing-required` | error | a required param is missing |
| `null-required` | error | a required param is null |
| `type-mismatch` | error | a value does not match its param's schema, a bound value's type does not fit (section 3), or a step is outside its action slot (section 4) |
| `excess-args` | error | more arguments than params; the extra ones are dropped |
| `unknown-component` | warning with `drop`, error with `fail` | the library has no such component |
| `unknown-function` | error | an `@Name` that is no built-in, function or action |
| `inline-reserved` | error | `Query` or `Mutation` used inline instead of as a statement |
| `no-root` | error, or warning when another statement calls the root component | no usable root |
| `bound-only` | error | a bound-only value is not a bound path (section 3) |
| `unknown-bound-path` | error | a bound path the record's schema does not have (section 3) |
| `incomplete` | error | the program ends inside an unfinished statement |
| `unresolved` | warning | a reference is never defined |
| `orphaned` | warning | a statement is not reachable from the root |
| `undeclared-state` | warning | `$name` is read, never declared and written by nothing, while `name` is a statement: `$name` is empty |
| `unknown-operator` | warning | `**`, which is not an operator: the value is 0. `@Pow(base, exponent)` is one, where the library has it |
| `too-many-nodes` | error | over `maxNodes`, or over the limits below |
| `too-deep` | error | over `maxDepth`; reported once |
| `string-too-long` | error | over `maxStringLength` |
| `action-not-allowed` | error | a step or action outside `allowedActions`, or a `type` field that names one or is computed (section 2) |

A statement that others use is built again for each use. The parser limits that for every program, also without a
policy: the second and later uses may add 100,000 nodes (25,000 while an answer streams), where 16 characters of text
count as one more node. `maxNodes` also limits the components that these uses add. One statement may nest 500 deep,
and so may a statement together with the statements that it uses. The parser leaves out a statement that goes over a
limit, before it builds it. It reports `too-many-nodes` for every statement that is too deep itself, and for the first
one that each other limit leaves out, not counting a statement that is left out already. `stats` then describes only a
part of the program, `orphaned` is empty, and there is no `undeclared-state`.
A lang-core `StreamParser` uses the limit of 25,000 until a call gets `complete: true`. A lang-core `ParseResult` has
these errors in `meta.leftOut` and not in `meta.errors`, because lang-core has no code for them; `toJson()` lists both.

lang-core has no `undeclared-state` and no `unknown-operator`. They are in `ParseReport.warnings` and make
`isClean` false, but a parse result in lang-core's form does not have them. A check that has only a JSON Schema does not know
which props a control writes, so it does not report a `$name` that is a prop by itself, or an item or a field of one.

## 6. Conformance vectors

`conformance/vectors.json` holds two kinds of vectors:

- Parse vectors have `expect`: the parse result `@openuidev/lang-core` gives the program against the
  spec named by the top-level `spec`. `make test-openui-conformance` checks them against lang-core.
- Validator vectors have `expectReport`. They run against the spec named by the top-level
  `validatorSpec` (`conformance/validator-spec.json`), with these optional inputs:
  - `bound`: the bound record names, with the `$`.
  - `boundSchemas`: a JSON Schema per bound record name; these names count as bound too.
  - `policy`: the policy, in the form of section 2.

  `expectReport` is the full report of section 5 without the `message` fields. The lang-core runner
  skips these vectors.

A validator passes when, for every validator vector, it gives exactly `expectReport`, issues in the
same order. The Dart tests (`test/validator_vectors_test.dart`) run every vector through
`validateProgram`, so the vectors cannot drift from the Dart validator, and they check that
`validator-spec.json` is the canonical spec of its library.

<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: AGPL-3.0-only
-->

# JavaScript expression parser (`sdmap_js`)

A parser for JavaScript expressions and simple statement lists, shared
by the Software Documentation Map analyzers that read JavaScript, such as
the `js` analyzer for the code of HTML event handlers
(`onclick="return confirmDelete(this.dataset.id)"`). It reads code into a
tree with byte offsets for every node, and reports what it cannot read as
a diagnostic. It has no runtime dependencies.

It **only parses**. Code is never run, loaded or evaluated.

It is not a parser of whole ECMAScript programs: it reads what
declarative JavaScript in HTML attributes needs, and reports the rest as
`unsupported_syntax`, so that callers say what they did not analyze
instead of guessing.

```elixir
{:ok, node} = SdmapJs.parse_statements("event.preventDefault(); return owners.remove(id)")
[_, %SdmapJs.Node{kind: :return, children: [call]}] = node.children
SdmapJs.Tree.callee(call)
#=> "owners.remove"
```

## What it reads

- tokens: names (Unicode letters, `$`, `_`, `\u` escapes), reserved
  words, numbers (decimal, `0x`, `0o`, `0b`, exponents, `_` separators,
  BigInt `n`), strings with their escapes, template literals with nested
  substitutions, regular expression literals (told apart from division by
  the token before), all punctuators, comments and line breaks;
- expressions: literals, array and object literals (shorthand and
  computed keys, spread), parentheses, `this`, `new`, member access
  (`.`, `?.`, `[…]`), calls with spread arguments, prefix and postfix
  operators, `typeof`, `void`, `delete`, every binary operator with
  JavaScript's precedence (`**` right-associative, `??`), the conditional
  operator, assignments (logical ones included), the comma operator, and
  arrow functions with an expression body;
- statement lists (`parse_statements/2`): expression statements,
  `return`, `var`, `let` and `const` with plain names, and empty
  statements, ended by `;`, a line break or the end (a simplified
  automatic semicolon insertion).

Not read, reported as `unsupported_syntax` with the construct as detail:
`if`, loops, `switch`, `try`, `throw` and other statements (the keyword),
blocks (`block`), `function` and `class`, arrow functions with a block
body (`arrow_block`), methods and accessors in object literals
(`method`), destructuring (`pattern`), tagged templates
(`tagged_template`) and `new.target`.

`SdmapJs.Tree` walks a tree, gives the dotted name of a chain of plain
names (`owners.remove`), the callee and arguments of a call, and the text
of a constant string.

## Untrusted input

The functions never raise on their input; they are pure, so the same
input and options give the same result on any machine. Limits keep
hostile input in check:

| Option | Default | Past the limit |
|---|---|---|
| `max_bytes` | 64 KiB | the input is refused |
| `max_depth` | 128 | the input is refused |
| `max_tokens` | 10,000 | the input is refused |

Diagnostics carry a code, the byte offset, line and column, and at most
the kind of a token, a keyword or punctuator, a construct or the name of
a limit, never names, strings or other text of the input, which may hold
secrets. Codes: `unexpected_character`, `unexpected_token`,
`unexpected_end`, `unterminated_string`, `unterminated_template`,
`unterminated_regex`, `unterminated_comment`, `invalid_escape`,
`invalid_number`, `unsupported_syntax` and `limit_exceeded`.

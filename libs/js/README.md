<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: AGPL-3.0-only
-->

# JavaScript and TypeScript parser (`sdmap_js`)

A parser for JavaScript and TypeScript, shared by the Software
Documentation Map analyzers that read them, such as the `js` analyzer for
the code of HTML event handlers
(`onclick="return confirmDelete(this.dataset.id)"`). It reads code into a
tree with byte offsets for every node, and reports what it cannot read as
a diagnostic. It has no runtime dependencies.

It **only parses**. Code is never run, loaded or evaluated.

```elixir
{:ok, program} = SdmapJs.parse_program(source, language: :typescript)
for %SdmapJs.Node{kind: :class} = class <- program.children, do: class.value
#=> ["OwnerListComponent"]

{:ok, node} = SdmapJs.parse_statements("event.preventDefault(); return owners.remove(id)")
[_, %SdmapJs.Node{kind: :return, children: [call]}] = node.children
SdmapJs.Tree.callee(call)
#=> "owners.remove"
```

## What it reads

- `parse_program/2`: whole files. All of ECMAScript (modules, classes with
  private names and static blocks, generators, `await`, destructuring,
  `using`, import attributes, regular expressions, automatic semicolons),
  all of TypeScript (types, interfaces, enums, namespaces, decorators,
  overloads, `as`, `satisfies`, `!`) and JSX. The options say the language,
  whether JSX may stand in it, and whether it is a module or a script.
- `parse_statements/2` and `parse_expression/2`: a piece of a script, such
  as the code of an event handler.
- `declared_functions/2`: only the names of the functions at the top level
  of a script, from its tokens, also where a page template has put its own
  syntax into the script.

`SdmapJs.Node` lists the kinds of nodes. What only is a type is kept apart
from what runs, so that JavaScript and TypeScript are read by the same code.

It reads what is valid and does not check it: what the grammar allows but
a later rule of the language forbids, such as two variables of one name, is
read as it stands. It does not know types: whether a name is a variable, a
class or a function is for the analyzer to find out.

It has been checked against two bodies of code: it reads all 49,298 valid
files of [test262](https://github.com/tc39/test262), and its trees equal
those of the TypeScript compiler 6.0, kind by kind and byte by byte, for
the valid test cases of TypeScript and for whole applications.

`SdmapJs.Tree` gives the dotted name of a chain of plain
names (`owners.remove`), the callee and arguments of a call, and the text
of a constant string.

## Untrusted input

The functions never raise on their input; they are pure, so the same
input and options give the same result on any machine. Limits keep
hostile input in check:

| Option | `parse_program/2` | other functions |
|---|---|---|
| `max_bytes` | 16 MiB | 64 KiB |
| `max_depth` | 1,000 | 128 |
| `max_tokens` | 5,000,000 | 10,000 |

Past a limit the input is refused. The work grows with the size of the
input, also where the parser has to try a reading and go back, as for
`(a) => b`.

Diagnostics carry a code, the byte offset, line and column, and at most
the kind of a token, a keyword or punctuator, or the name of a limit, never
names, strings or other text of the input, which may hold secrets. Codes: `unexpected_character`, `unexpected_token`,
`unexpected_end`, `unterminated_string`, `unterminated_template`,
`unterminated_regex`, `unterminated_comment`, `invalid_escape`,
`invalid_number` and `limit_exceeded`.

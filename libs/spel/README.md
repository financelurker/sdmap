<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: AGPL-3.0-only
-->

# SpEL parser (`sdmap_spel`)

A parser for the [Spring Expression Language](https://docs.spring.io/spring-framework/reference/core/expressions.html)
(SpEL), shared by the Software Documentation Map analyzers that read
Spring code and templates: `@Value`, `@PreAuthorize`, `@Cacheable`
keys, `@ConditionalOnExpression`, Thymeleaf with Spring. It reads an
expression into a tree with byte offsets for every node, and reports
what is broken as diagnostics. It has no runtime dependencies.

It **only parses**. An expression is never evaluated: no method is
called, no class is loaded, no bean is looked up.

```elixir
{:ok, node} = SdmapSpel.parse("owner?.pets.?[age > 2].![name]")
SdmapSpel.Tree.references(node)
#=> [{:property, "owner"}]

{:ok, template} = SdmapSpel.parse_template("#{${app.timeout:30} * 1000}")
[%{kind: :expression, node: %SdmapSpel.Node{kind: :op, value: "*"}}] = template.parts
```

## What it reads

The grammar and precedence of Spring's `SpelExpressionParser`:

- literals: integers (also hexadecimal and `L`), reals (with exponent,
  `f`/`d`), strings in single or double quotes (a doubled quote stands
  for itself), `true`, `false`, `null`;
- properties, methods, indexers, safe navigation (`?.`), variables
  (`#name`, `#this`, `#root`) and functions (`#f(…)`), bean references
  (`@name`, `&factory`, `@'quoted'`), types (`T(java.lang.Math)`),
  constructors (`new …(…)`) and arrays (`new int[]{…}`), inline lists
  and maps;
- selection (`.?[…]`, `.^[…]`, `.$[…]`) and projection (`.![…]`);
- operators: `or`/`||`, `and`/`&&`, `not`/`!`, the relational operators
  and their textual forms (`eq`, `ne`, `lt`, `le`, `gt`, `ge`),
  `instanceof`, `matches`, `between`, `+ - * / %` (`div`, `mod`), `^`,
  prefix and postfix `++` and `--`, the ternary operator, the Elvis
  operator `?:` and assignment;
- Spring property placeholders `${key:default}`, inside expressions and
  in templates.

`SdmapSpel.parse_template/2` reads text with expressions between `#{` and
`}` (other delimiters as options) and placeholders, and goes on after a
broken expression. `SdmapSpel.Tree` walks a tree, gives the names of a
chain of properties (`owner.lastName`) and what an expression refers to
(root properties, variables, beans, types, placeholders), and which
methods it calls on what (`@guard.mayRead(#order.owner())`).

## Untrusted input

The functions never raise on their input; they are pure, so the same
input and options give the same result on any machine. Limits keep
hostile input in check:

| Option | Default | Past the limit |
|---|---|---|
| `max_bytes` | 64 KiB | the input is refused |
| `max_depth` | 128 | the expression is refused |
| `max_tokens` | 10,000 per expression | the expression is refused |

Diagnostics carry a code, the byte offset, line and column, and at most
the kind of a token, an operator or the name of a limit, never text of
the input, which may hold secrets. Codes: `empty_expression`,
`unexpected_character`, `unexpected_token`, `unexpected_end`,
`expected_name`, `expected_token`, `unterminated_string`,
`unclosed_placeholder`, `unclosed_expression` (templates) and
`limit_exceeded`.

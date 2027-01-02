# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJs.Node do
  @moduledoc """
  A node of parsed JavaScript or TypeScript.

  `kind` says what it is, `value` holds its name, literal or operator, and
  `children` its parts in source order. `offset` and `length` are the
  bytes of the node in the input, so that callers can show it as written.
  Parentheses have no node of their own.

  * `types` holds what only is a type: type parameters and arguments, the
    type after a `:`, and what a class implements. So `children` is what
    runs, and a reader of JavaScript can leave the types aside.
  * `modifiers` are the words and marks before or after the name, as
    written: `export`, `default`, `async`, `static`, `*`, `?`, `...`.
  * `optional` is `true` for a member access or call reached with `?.`.

  ### Literals and names

  | `kind` | `value` | `children` |
  |---|---|---|
  | `:identifier` | the name, with escapes undone | none |
  | `:this` | `nil` | none |
  | `:super` | `nil` | none |
  | `:null` | `nil` | none |
  | `:boolean` | `true` or `false` | none |
  | `:number` | the number as written, such as `"0x1F"` or `"10n"` | none |
  | `:string` | the text, with escapes undone | none |
  | `:template` | the strings between the substitutions, with escapes undone | the substitutions |
  | `:regex` | `{pattern, flags}` as written | none |
  | `:private_name` | the name, such as `#count`, before `in` | none |
  | `:meta` | `new.target` or `import.meta` | none |
  | `:import_function` | `import`, or for example `import.defer`: what `import(…)` calls | none |

  ### Expressions

  | `kind` | `value` | `children` |
  |---|---|---|
  | `:array` | `nil` | the elements (`nil` for a hole, `:spread`) |
  | `:object` | `nil` | `:property`, `:method`, `:getter`, `:setter` and `:spread` nodes |
  | `:property` | `:init`, `:shorthand` or `:computed` | key, value |
  | `:default` | `nil` | for `{a = 1}`, which is only valid as a pattern: the name, its default |
  | `:member` | the property name | the object |
  | `:index` | `nil` | the object, the index |
  | `:call` | `nil` | the callee, then the arguments |
  | `:new` | `nil` | the callee, then the arguments |
  | `:tagged` | `nil` | the tag, the `:template` |
  | `:spread` | `nil` | the operand |
  | `:unary` | `!`, `-`, `+`, `~`, `typeof`, `void` or `delete` | the operand |
  | `:update` | `++` or `--`; `{:postfix, op}` after the operand | the operand |
  | `:binary` | the operator, logical ones (`&&`, `\\|\\|`, `??`) included | left, right |
  | `:conditional` | `nil` | condition, then, else |
  | `:assign` | the operator, such as `=` or `+=` | target, value |
  | `:sequence` | `nil` | the expressions of `a, b` |
  | `:await` | `nil` | the operand |
  | `:yield` | `*` for `yield*` | the operand, if any |
  | `:as` | `as` or `satisfies` | the operand (the type is in `types`) |
  | `:assertion` | `nil` | the operand of `<T>x` |
  | `:non_null` | `nil` | the operand of `x!` |
  | `:typed` | `nil` | the function of `f<T>` without a call |

  ### Functions and classes

  | `kind` | `value` | `children` |
  |---|---|---|
  | `:function` | the name | `:parameter` nodes, then the `:block` unless it only is declared |
  | `:function_expression` | the name, if any | as `:function` |
  | `:arrow` | `nil` | `:parameter` nodes, then the body: a `:block` or an expression |
  | `:parameter` | the name, or `nil` for a pattern | decorators, the pattern, the default |
  | `:class` | the name | decorators, `:extends`, then the members |
  | `:class_expression` | the name, if any | as `:class` |
  | `:extends` | `nil` | `:heir` nodes |
  | `:implements` | `nil` | `:heir` nodes |
  | `:heir` | `nil` | the expression that names what is extended or implemented |
  | `:decorator` | `nil` | the expression after the `@` |
  | `:method` | the name, or `nil` if it is computed | decorators, `:computed`, then as `:function` |
  | `:getter` | as `:method` | as `:method` |
  | `:setter` | as `:method` | as `:method` |
  | `:constructor` | `constructor` | as `:method` |
  | `:field` | the name, or `nil` if it is computed | decorators, `:computed`, the value |
  | `:computed` | `nil` | the expression of a name in brackets |
  | `:static_block` | `nil` | the `:block` |

  ### Patterns

  | `kind` | `value` | `children` |
  |---|---|---|
  | `:object_pattern` | `nil` | `:binding` nodes |
  | `:array_pattern` | `nil` | `:binding` nodes (`nil` for a hole) |
  | `:binding` | the name, or `nil` for a pattern | the `:key` if it is written, the pattern, the default |
  | `:key` | the name of the property, or `nil` if it is computed | `:computed`, if it is |

  ### Statements

  | `kind` | `value` | `children` |
  |---|---|---|
  | `:statements` | `nil` | the statements of the whole input |
  | `:block` | `nil` | the statements |
  | `:empty` | `nil` | none |
  | `:expression_statement` | `nil` | the expression |
  | `:declaration` | `var`, `let`, `const`, `using` or `await using` | `:declarator` nodes |
  | `:declarator` | the name, or `nil` for a pattern | the pattern, the value |
  | `:if` | `nil` | condition, then, else if there is one |
  | `:for` | `nil` | start, condition, step (`nil` where missing), body |
  | `:for_in` | `nil` | the variable, the object, the body |
  | `:for_of` | `nil` | the variable, the list, the body |
  | `:while` | `nil` | condition, body |
  | `:do` | `nil` | body, condition |
  | `:switch` | `nil` | the value, then the cases |
  | `:case` | `nil` | the value, then the statements |
  | `:default_case` | `nil` | the statements |
  | `:try` | `nil` | the block, the `:catch`, the last block (`nil` where missing) |
  | `:catch` | `nil` | the `:declarator` if there is one, the block |
  | `:throw` | `nil` | the value |
  | `:return` | `nil` | the value, if any |
  | `:break` | the label, if any | none |
  | `:continue` | the label, if any | none |
  | `:labeled` | the label | the statement |
  | `:with` | `nil` | the object, the body |
  | `:debugger` | `nil` | none |

  ### Modules

  | `kind` | `value` | `children` |
  |---|---|---|
  | `:import` | the source | `:import_specifier` nodes, `:import_attributes` |
  | `:import_specifier` | `{imported, local}`, with `default` and `*` as what is imported | none |
  | `:import_attributes` | `nil` | `:property` nodes |
  | `:import_equals` | the name | `:require` or `:entity` |
  | `:require` | the source | none |
  | `:entity` | the name, such as `Outer.Inner` | none |
  | `:export` | the source, if any | `:export_specifier` nodes, `:import_attributes` |
  | `:export_specifier` | `{local, exported}` | none |
  | `:export_default` | `nil` | the expression |
  | `:export_equals` | `nil` | the expression |
  | `:export_namespace` | the name | none |

  ### Declarations of TypeScript

  | `kind` | `value` | `children` |
  |---|---|---|
  | `:interface` | the name | the members (`:extends` is in `types`) |
  | `:type_alias` | the name | the type |
  | `:enum` | the name | `:enum_member` nodes |
  | `:enum_member` | the name | the value, if any |
  | `:namespace` | the name, such as `A.B`, or `global` | the `:block`, if any |
  | `:ambient_module` | the name of the module | the `:block`, if any |
  | `:index_signature` | `nil` | the `:parameter` |
  | `:call_signature` | `nil` | `:parameter` nodes |
  | `:construct_signature` | `nil` | `:parameter` nodes |
  | `:method_signature` | the name, or `nil` if it is computed | `:computed`, `:parameter` nodes |
  | `:property_signature` | the name, or `nil` if it is computed | `:computed` |

  ### Types

  | `kind` | `value` | `children` |
  |---|---|---|
  | `:keyword_type` | the word, such as `string` | none |
  | `:literal_type` | `nil` | the literal |
  | `:template_type` | as `:template` | the types in the substitutions |
  | `:type_reference` | the name, such as `ns.Page` | none (the arguments are in `types`) |
  | `:type_query` | the name after `typeof` | none |
  | `:import_type` | the name in the module, if any | the source, the options |
  | `:array_type` | `nil` | the type of the elements |
  | `:tuple_type` | `nil` | the types of the elements |
  | `:named_type` | the name of the element | its type |
  | `:optional_type` | `nil` | the type |
  | `:rest_type` | `nil` | the type |
  | `:union_type` | `nil` | the types |
  | `:intersection_type` | `nil` | the types |
  | `:conditional_type` | `nil` | the type, what it extends, then, else |
  | `:infer_type` | the name | what it extends, if anything |
  | `:type_operator` | `keyof`, `unique` or `readonly` | the type |
  | `:indexed_type` | `nil` | the type, the index |
  | `:mapped_type` | `nil` | the type after `as`, the type of the values (the key is in `types`) |
  | `:type_literal` | `nil` | the members |
  | `:function_type` | `nil` | `:parameter` nodes (what it returns is in `types`) |
  | `:constructor_type` | `nil` | as `:function_type` |
  | `:type_predicate` | the name of the parameter | the type, if any |
  | `:type_parameter` | the name | what it extends (`nil` if only a default follows), the default |

  ### JSX

  | `kind` | `value` | `children` |
  |---|---|---|
  | `:jsx_element` | the name, or `nil` for a fragment | attributes, then the content |
  | `:jsx_attribute` | the name | the value, if any |
  | `:jsx_text` | the text as written | none |
  | `:jsx_expression` | `nil` | the expression, if any |
  """

  @enforce_keys [:kind, :offset, :length]
  defstruct [
    :kind,
    :value,
    :offset,
    :length,
    children: [],
    types: [],
    modifiers: [],
    optional: false
  ]

  @typedoc "The kind of a node, one of the tables above."
  @type kind :: atom()

  @typedoc "A node of parsed JavaScript or TypeScript."
  @type t :: %__MODULE__{
          kind: kind(),
          value: term(),
          offset: non_neg_integer(),
          length: non_neg_integer(),
          children: [t() | nil],
          types: [t()],
          modifiers: [String.t()],
          optional: boolean()
        }
end

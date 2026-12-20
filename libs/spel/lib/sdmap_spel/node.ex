# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapSpel.Node do
  @moduledoc """
  A node of a parsed expression.

  `kind` says what it is, `value` holds its name, literal or operator, and
  `children` its operands or arguments in source order. `offset` and
  `length` are the bytes of the node in the input (the whole input passed
  to `SdmapSpel.parse/2` or `SdmapSpel.parse_template/2`), so that callers can
  show the node as written. `null_safe` is `true` for a step of a chain
  reached with `?.`.

  | `kind` | `value` | `children` |
  |---|---|---|
  | `:int`, `:long`, `:real` | the number as written, such as `"0x1F"`, `"10L"` or `"1.5e3"` | none |
  | `:string` | the text, with doubled quotes undone | none |
  | `:boolean` | `true` or `false` | none |
  | `:null` | `nil` | none |
  | `:property` | the name | none |
  | `:method` | the name | the arguments |
  | `:indexer` | `nil` | the index |
  | `:compound` | `nil` | the steps of a chain such as `a.b[0].c()`, at least two |
  | `:variable` | the name without `#`, such as `"this"` or `"root"` | none |
  | `:function` | the name without `#` | the arguments |
  | `:bean` | `{"@", name}`, or `{"&", name}` for a factory bean | none |
  | `:type` | the class name, with `[]` for each array dimension | none |
  | `:constructor` | the class name | the arguments |
  | `:array` | the element type | the dimensions (`nil` where empty), then the initializer (`:list`) if any |
  | `:list` | `nil` | the elements |
  | `:map` | `nil` | key, value, key, value, … |
  | `:selection` | `:all` (`.?[…]`), `:first` (`.^[…]`) or `:last` (`.$[…]`) | the condition |
  | `:projection` | `nil` | the expression |
  | `:op` | the operator (see below) | one operand (prefix and postfix operators) or two |
  | `:ternary` | `nil` | condition, then, else |
  | `:elvis` | `nil` | value, default |
  | `:assign` | `nil` | target, value |
  | `:placeholder` | `{key, default}`: a Spring property placeholder `${key:default}`, `default` `nil` if absent | none |

  Operators are named in one way, whatever the spelling in the input:
  `or` (also `||`), `and` (`&&`), `not` (`!`), `==` (`eq`), `!=` (`ne`),
  `<` (`lt`), `<=` (`le`), `>` (`gt`), `>=` (`ge`), `+`, `-`, `*`, `/`
  (`div`), `%` (`mod`), `^`, `instanceof`, `matches`, `between`, and the
  prefix and postfix `++` and `--`. Postfix `++` and `--` have the value
  `"x++"` and `"x--"`.
  """

  @enforce_keys [:kind, :offset, :length]
  defstruct [:kind, :value, :offset, :length, children: [], null_safe: false]

  @typedoc "The kind of a node."
  @type kind ::
          :int
          | :long
          | :real
          | :string
          | :boolean
          | :null
          | :property
          | :method
          | :indexer
          | :compound
          | :variable
          | :function
          | :bean
          | :type
          | :constructor
          | :array
          | :list
          | :map
          | :selection
          | :projection
          | :op
          | :ternary
          | :elvis
          | :assign
          | :placeholder

  @typedoc "A node of a parsed expression."
  @type t :: %__MODULE__{
          kind: kind(),
          value: term(),
          offset: non_neg_integer(),
          length: non_neg_integer(),
          children: [t() | nil],
          null_safe: boolean()
        }
end

# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJs.Node do
  @moduledoc """
  A node of parsed JavaScript.

  `kind` says what it is, `value` holds its name, literal or operator, and
  `children` its parts in source order. `offset` and `length` are the
  bytes of the node in the input, so that callers can show it as written.
  `optional` is `true` for a member access or call reached with `?.`.

  | `kind` | `value` | `children` |
  |---|---|---|
  | `:identifier` | the name, with escapes undone | none |
  | `:this` | `nil` | none |
  | `:null` | `nil` | none |
  | `:boolean` | `true` or `false` | none |
  | `:number` | the number as written, such as `"0x1F"` or `"10n"` | none |
  | `:string` | the text, with escapes undone | none |
  | `:template` | the cooked strings between the substitutions | the substitutions |
  | `:regex` | `{pattern, flags}` as written | none |
  | `:array` | `nil` | the elements (`nil` for a hole, `:spread`) |
  | `:object` | `nil` | `:property` nodes |
  | `:property` | `:init`, `:shorthand` or `:computed` | key, value (`:spread` alone for `...x`) |
  | `:member` | the property name | the object |
  | `:index` | `nil` | the object, the index |
  | `:call` | `nil` | the callee, then the arguments |
  | `:new` | `nil` | the callee, then the arguments |
  | `:spread` | `nil` | the operand |
  | `:unary` | `!`, `-`, `+`, `~`, `typeof`, `void` or `delete` | the operand |
  | `:update` | `++` or `--`; `{:postfix, op}` after the operand | the operand |
  | `:binary` | the operator, logical ones (`&&`, `\\|\\|`, `??`) included | left, right |
  | `:conditional` | `nil` | condition, then, else |
  | `:assign` | the operator, such as `=` or `+=` | target, value |
  | `:sequence` | `nil` | the expressions of `a, b` |
  | `:arrow` | `nil` | the parameters (`:identifier`, `:default`, `:rest`), then the body |
  | `:default` | `nil` | the parameter, its default |
  | `:rest` | `nil` | the parameter |
  | `:statements` | `nil` | the statements |
  | `:expression_statement` | `nil` | the expression |
  | `:return` | `nil` | the value, if any |
  | `:declaration` | `var`, `let` or `const` | `:declarator` nodes |
  | `:declarator` | the name | the initializer, if any |
  | `:empty` | `nil` | none |
  """

  @enforce_keys [:kind, :offset, :length]
  defstruct [:kind, :value, :offset, :length, children: [], optional: false]

  @typedoc "The kind of a node."
  @type kind ::
          :identifier
          | :this
          | :null
          | :boolean
          | :number
          | :string
          | :template
          | :regex
          | :array
          | :object
          | :property
          | :member
          | :index
          | :call
          | :new
          | :spread
          | :unary
          | :update
          | :binary
          | :conditional
          | :assign
          | :sequence
          | :arrow
          | :default
          | :rest
          | :statements
          | :expression_statement
          | :return
          | :declaration
          | :declarator
          | :empty

  @typedoc "A node of parsed JavaScript."
  @type t :: %__MODULE__{
          kind: kind(),
          value: term(),
          offset: non_neg_integer(),
          length: non_neg_integer(),
          children: [t() | nil],
          optional: boolean()
        }
end

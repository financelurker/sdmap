# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJs.Declared do
  @moduledoc false
  # The functions that a script declares at its top level, read from its tokens without a
  # parse: a script in the template of a page may hold the syntax of the template language,
  # such as `var id = [[${owner.id}]];`, which no parser of JavaScript accepts.

  import SdmapJs.Cursor, only: [at?: 2, next: 1, reread: 4]

  alias SdmapJs.{Cursor, Lexer}

  # After these words a `/` divides; after others it starts a regular expression.
  @values ~w(this super null true false)

  @doc false
  @spec names(Cursor.t()) :: [String.t()]
  def names(p), do: p |> whole(nil) |> names(0, true, [])

  # With the depth of brackets, and whether a statement starts here: at the start, after a
  # `;`, after a block, or on a new line.
  defp names(%{type: :eof}, _depth, _start, acc), do: acc |> Enum.reverse() |> Enum.uniq()
  defp names(%{nl: true} = p, 0, false, acc), do: names(p, 0, true, acc)

  defp names(%{type: :name, value: "async"} = p, 0, true, acc),
    do: names(step(p), 0, true, acc)

  defp names(%{type: :keyword, value: "function"} = p, 0, true, acc) do
    case step(p) do
      %{type: :name, value: name} = p -> names(step(p), 0, false, [name | acc])
      p -> names(p, 0, false, acc)
    end
  end

  defp names(%{type: type, value: word} = p, 0, true, acc)
       when type in [:name, :keyword] and word in ["var", "let", "const"] do
    name = step(p)
    equals = if name.type == :name, do: step(name)

    if equals && at?(equals, "=") do
      value = step(equals)
      names(value, 0, false, if(function?(value), do: [name.value | acc], else: acc))
    else
      names(name, 0, false, acc)
    end
  end

  defp names(%{type: :punct, value: value} = p, depth, _start, acc) when value in ["{", "(", "["],
    do: names(step(p), depth + 1, false, acc)

  defp names(%{type: :punct, value: value} = p, depth, _start, acc)
       when value in ["}", ")", "]"] do
    depth = max(depth - 1, 0)
    names(step(p), depth, depth == 0 and value == "}", acc)
  end

  defp names(p, depth, _start, acc), do: names(step(p), depth, depth == 0 and at?(p, ";"), acc)

  defp function?(%{type: :keyword, value: "function"}), do: true
  defp function?(%{type: :name, value: "async"}), do: true
  defp function?(%{type: :name} = p), do: at?(step(p), "=>")
  defp function?(p) when at?(p, "("), do: arrow?(step(p), 1)
  defp function?(_p), do: false

  # Whether the parentheses that opened before `p` close before a `=>`.
  defp arrow?(%{type: :eof}, _depth), do: false
  defp arrow?(p, depth) when at?(p, "("), do: arrow?(step(p), depth + 1)
  defp arrow?(p, 1) when at?(p, ")"), do: at?(step(p), "=>")
  defp arrow?(p, depth) when at?(p, ")"), do: arrow?(step(p), depth - 1)
  defp arrow?(p, depth), do: arrow?(step(p), depth)

  ## Tokens

  defp step(p), do: whole(next(p), p)

  # The token with all of a regular expression or a template, which `before` tells from a
  # division.
  defp whole(%{type: :punct, value: slash} = p, before) when slash in ["/", "/="] do
    if divides?(before) do
      p
    else
      {value, stop} = Lexer.regex(p.source, p.at)
      reread(p, :regex, value, stop)
    end
  end

  defp whole(%{type: :template} = p, _before), do: template(p, p.stop)
  defp whole(p, _before), do: p

  defp divides?(nil), do: false
  defp divides?(%{type: :punct, value: value}), do: value in [")", "]", "}"]
  defp divides?(%{type: :keyword, value: value}), do: value in @values
  defp divides?(_before), do: true

  defp template(p, from) do
    case Lexer.template(p.source, from, p.at) do
      {_text, :close, stop} ->
        %{p | stop: stop}

      {_text, :open, stop} ->
        q = p |> reread(:punct, "{", stop) |> step() |> substitution(0)
        template(%{q | type: :template, value: nil, at: p.at, nl: p.nl}, q.stop)
    end
  end

  # The `}` that ends a substitution.
  defp substitution(%{type: :eof, at: at}, _depth),
    do: throw({:js, :unterminated_template, at, nil})

  defp substitution(p, 0) when at?(p, "}"), do: p
  defp substitution(p, depth) when at?(p, "}"), do: substitution(step(p), depth - 1)
  defp substitution(p, depth) when at?(p, "{"), do: substitution(step(p), depth + 1)
  defp substitution(p, depth), do: substitution(step(p), depth)
end

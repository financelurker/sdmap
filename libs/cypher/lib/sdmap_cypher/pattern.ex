# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapCypher.Pattern do
  @moduledoc """
  Reads a path pattern of a Cypher query, such as
  `(p:Person)-[r:ACTED_IN]->(m:Movie {title: $title})`, from its tokens.
  """

  alias SdmapCypher.Lexer

  @typedoc """
  A node or relationship of a pattern: its variable, its labels or types,
  the keys of its property map, and the tokens of its `WHERE`.
  """
  @type part :: %{
          var: String.t() | nil,
          names: [String.t()],
          properties: [String.t()],
          where: [Lexer.token()]
        }

  @typedoc "A relationship with the nodes it leads from and to, or none if undirected."
  @type step :: {part(), {part(), part()} | nil}

  @doc """
  The path at the start of the tokens, as its nodes and relationships and
  the tokens after it, or `:error` if no node pattern starts there.
  """
  @spec path([Lexer.token()]) :: {:ok, [part()], [step()], [Lexer.token()]} | :error
  def path(tokens) do
    with {:ok, node, rest} <- node_part(tokens), do: steps(rest, node, [node], [])
  end

  defp steps(tokens, left, nodes, steps) do
    case relationship(tokens) do
      {:ok, relationship, direction, rest} ->
        step(node_part(rest), {relationship, direction, rest}, left, {nodes, steps})

      :error ->
        {:ok, Enum.reverse(nodes), Enum.reverse(steps), tokens}
    end
  end

  defp step({:ok, right, rest}, {relationship, direction, _}, left, {nodes, steps}),
    do:
      steps(rest, right, [right | nodes], [{relationship, ends(direction, left, right)} | steps])

  # The other end is no plain node, such as a quantified path.
  defp step(:error, {relationship, direction, rest}, left, {nodes, steps}) do
    steps = [{relationship, ends(direction, left, part(nil, [], [], []))} | steps]
    {:ok, Enum.reverse(nodes), Enum.reverse(steps), rest}
  end

  defp ends(:right, left, right), do: {left, right}
  defp ends(:left, left, right), do: {right, left}
  defp ends(nil, _left, _right), do: nil

  defp node_part([?( | rest]), do: part(rest, ?))
  defp node_part(_tokens), do: :error

  defp relationship([?<, ?- | rest]), do: arrow(rest, true)
  defp relationship([?- | rest]), do: arrow(rest, false)
  defp relationship(_tokens), do: :error

  defp arrow([?[ | rest], left?) do
    case part(rest, ?]) do
      {:ok, part, [?- | rest]} -> head(part, rest, left?)
      _ -> :error
    end
  end

  defp arrow([?- | rest], left?), do: head(part(nil, [], [], []), rest, left?)
  defp arrow(_tokens, _left?), do: :error

  defp head(part, [?> | rest], true), do: {:ok, part, nil, rest}
  defp head(part, [?> | rest], false), do: {:ok, part, :right, rest}
  defp head(part, rest, true), do: {:ok, part, :left, rest}
  defp head(part, rest, false), do: {:ok, part, nil, rest}

  # What stands between the brackets: a variable, labels or types, a
  # length (`*1..3`), properties and a condition, each optional.
  defp part(tokens, close) do
    {var, rest} = variable(tokens)
    {names, rest} = names(rest)
    rest = path_length(rest)
    {properties, rest} = properties(rest)

    case rest do
      [^close | rest] ->
        {:ok, part(var, names, properties, []), rest}

      [{:name, where} | rest] ->
        with true <- String.upcase(where) == "WHERE",
             {inner, rest} <- until(rest, close, 0, []) do
          {:ok, part(var, names, properties, inner), rest}
        else
          _ -> :error
        end

      _ ->
        :error
    end
  end

  defp part(var, names, properties, where),
    do: %{var: var, names: names, properties: properties, where: where}

  defp variable([{kind, name} | rest] = tokens) when kind in [:name, :quoted] do
    if kind == :name and String.upcase(name) in ["IS", "WHERE"],
      do: {nil, tokens},
      else: {name, rest}
  end

  defp variable(tokens), do: {nil, tokens}

  @doc """
  The labels or types at the start of the tokens (`:A:B`, `:A|B`, `:A&!B`,
  `IS A`), without negated ones, and the tokens after them.
  """
  @spec names([Lexer.token()]) :: {[String.t()], [Lexer.token()]}
  def names([?: | rest]), do: expression(rest, [])

  def names([{:name, is}, {kind, _} = name | rest]) when kind in [:name, :quoted] do
    if String.upcase(is) == "IS" and not null?(name),
      do: expression([name | rest], []),
      else: {[], [{:name, is}, name | rest]}
  end

  def names(tokens), do: {[], tokens}

  defp null?({:name, name}), do: String.upcase(name) in ["NULL", "NOT"]
  defp null?(_quoted), do: false

  defp expression([?!, {_, _} | rest], acc), do: operator(rest, acc)
  defp expression([{_, name} | rest], acc), do: operator(rest, [name | acc])
  # Any label, a group, or one computed at run time.
  defp expression([?% | rest], acc), do: operator(rest, acc)

  defp expression([open | rest], acc) when open in [?(, ?$, ?!] do
    rest = if open == ?$, do: Enum.drop(rest, 1), else: rest

    case open != ?! && until(rest, ?), 0, []) do
      {inner, rest} when open == ?( ->
        {names, _} = expression(inner, [])
        operator(rest, Enum.reverse(names) ++ acc)

      {_computed, rest} ->
        operator(rest, acc)

      _ ->
        {Enum.reverse(acc), rest}
    end
  end

  defp expression(rest, acc), do: {Enum.reverse(acc), rest}

  defp operator([?|, ?: | rest], acc), do: expression(rest, acc)
  defp operator([o | rest], acc) when o in [?|, ?&, ?:], do: expression(rest, acc)
  defp operator(rest, acc), do: {Enum.reverse(acc), rest}

  defp path_length([?* | rest]), do: Enum.drop_while(rest, &(&1 in [:value, ?.]))
  defp path_length(rest), do: rest

  defp properties([:value | rest]), do: {[], rest}

  defp properties([?{ | rest] = tokens) do
    case until(rest, ?}, 0, []) do
      {inner, rest} -> {keys(inner), rest}
      nil -> {[], tokens}
    end
  end

  defp properties(tokens), do: {[], tokens}

  @doc "The keys of a map, from the tokens between its braces."
  @spec keys([Lexer.token()]) :: [String.t()]
  def keys(tokens), do: keys(tokens, 0, true, [])

  defp keys([{_, name}, ?: | rest], 0, true, acc), do: keys(rest, 0, false, [name | acc])
  defp keys([?, | rest], 0, _start?, acc), do: keys(rest, 0, true, acc)
  defp keys([o | rest], d, _start?, acc) when o in ~c"([{", do: keys(rest, d + 1, false, acc)
  defp keys([c | rest], d, _start?, acc) when c in ~c")]}", do: keys(rest, d - 1, false, acc)
  defp keys([_ | rest], d, _start?, acc), do: keys(rest, d, false, acc)
  defp keys([], _d, _start?, acc), do: Enum.reverse(acc)

  @doc """
  The tokens up to the bracket `close` that ends the open one, and those
  after it, or nil if it is not closed.
  """
  @spec until([Lexer.token()], char(), non_neg_integer(), [Lexer.token()]) ::
          {[Lexer.token()], [Lexer.token()]} | nil
  def until([close | rest], close, 0, acc), do: {Enum.reverse(acc), rest}
  def until([o | rest], close, d, acc) when o in ~c"([{", do: until(rest, close, d + 1, [o | acc])

  def until([c | rest], close, d, acc) when c in ~c")]}",
    do: if(d > 0, do: until(rest, close, d - 1, [c | acc]))

  def until([t | rest], close, d, acc), do: until(rest, close, d, [t | acc])
  def until([], _close, _d, _acc), do: nil
end

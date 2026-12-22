# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapCypher do
  @moduledoc """
  Reads what a Cypher query, the query language of Neo4j, does with a graph
  database: the labels of the nodes and the types of the relationships it
  reads and writes, their properties, and the procedures it calls.

  This is a tolerant reader, not a validating parser: the input is
  untrusted, so it never raises, and what it does not understand is
  skipped. Nothing is executed. The result holds names only, never a value
  from the query.
  """

  alias SdmapCypher.{Lexer, Pattern}

  @max_bytes 64 * 1024
  @max_tokens 10_000

  @typedoc "Whether a query reads or writes, sorted."
  @type access :: [:read | :write]

  @typedoc """
  What a query uses, each list sorted by name. The `ends` of a relationship
  are the labels it leads from and to, `nil` for one the query does not
  name.
  """
  @type uses :: %{
          nodes: [%{label: String.t(), access: access(), properties: [String.t()]}],
          relationships: [
            %{
              type: String.t(),
              access: access(),
              properties: [String.t()],
              ends: [{String.t() | nil, String.t() | nil}]
            }
          ],
          procedures: [String.t()]
        }

  # Clauses that end the clause before them, by what their patterns do.
  @clauses %{
    "MATCH" => :read,
    "CREATE" => :write,
    "MERGE" => :write,
    "INSERT" => :write,
    "SET" => :change,
    "REMOVE" => :change,
    "DELETE" => :delete
  }
  @others ~w(WITH UNWIND RETURN YIELD WHERE FOREACH ORDER SKIP LIMIT ON OPTIONAL DETACH NODETACH
             USE LOAD FINISH FILTER LET USING)
  @schema ~w(INDEX CONSTRAINT RANGE TEXT POINT FULLTEXT VECTOR LOOKUP BTREE DATABASE COMPOSITE
             ALIAS USER ROLE OR)
  @subqueries ~w(CALL EXISTS COUNT COLLECT)

  @doc """
  What a query uses.

      iex> {:ok, uses} = SdmapCypher.uses("MATCH (p:Person)-[:ACTED_IN]->(m:Movie) RETURN m.title")
      iex> uses.nodes
      [
        %{label: "Movie", access: [:read], properties: ["title"]},
        %{label: "Person", access: [:read], properties: []}
      ]
      iex> uses.relationships
      [%{type: "ACTED_IN", access: [:read], properties: [], ends: [{"Person", "Movie"}]}]

      iex> {:ok, uses} = SdmapCypher.uses("MATCH (u:User)-[r:RATED]->() DELETE r")
      iex> uses.relationships
      [%{type: "RATED", access: [:read, :write], properties: [], ends: [{"User", nil}]}]

      iex> {:ok, uses} = SdmapCypher.uses("CALL gds.pageRank.stream('g') YIELD nodeId")
      iex> uses.procedures
      ["gds.pageRank.stream"]
  """
  @spec uses(binary()) :: {:ok, uses()} | {:error, :limit_exceeded | :invalid_encoding}
  def uses(text) when is_binary(text) do
    cond do
      byte_size(text) > @max_bytes -> {:error, :limit_exceeded}
      not String.valid?(text) -> {:error, :invalid_encoding}
      true -> with {:ok, tokens} <- Lexer.tokens(text, @max_tokens), do: {:ok, read(tokens)}
    end
  end

  # The state of the reader: the names each variable stands for, the other
  # names of variables, what was found about names and variables, and the
  # facts of the queries before the last `UNION` or `;`.
  defp read(tokens) do
    state = %{vars: %{}, aliases: %{}, found: [], facts: [], mode: :read, open: []}
    state = tokens |> scan(nil, state) |> finish()
    facts = Enum.uniq(state.facts)

    %{
      nodes: for({label, f} <- by_name(facts, :node), do: Map.put(f, :label, label)),
      relationships:
        for {type, f} <- by_name(facts, :relationship) do
          ends = for {:ends, ^type, from, to} <- facts, do: {from, to}
          Map.merge(f, %{type: type, ends: Enum.sort(ends)})
        end,
      procedures: Enum.sort(for {:procedure, name} <- facts, do: name)
    }
  end

  defp by_name(facts, kind) do
    facts
    |> Enum.filter(&match?({_, {^kind, _}, _}, &1))
    |> Enum.group_by(fn {_, {_, name}, _} -> name end)
    |> Enum.sort()
    |> Enum.map(fn {name, facts} ->
      {name,
       %{
         access: Enum.sort(for {:access, _, a} <- facts, do: a),
         properties: Enum.sort(for {:property, _, p} <- facts, do: p)
       }}
    end)
  end

  ## Clauses

  # Goes through the tokens with the one before them, `before`.
  defp scan([], _before, state), do: state
  defp scan([?; | rest], _before, state), do: scan(rest, nil, finish(state))

  # What follows a dot is a property, not a keyword.
  defp scan([?., {_, _} = name | rest], _before, state), do: scan(rest, name, state)

  defp scan([{:name, name} = token | rest], before, state) do
    if map_key?(before, rest, state),
      do: scan(tl(rest), ?:, state),
      else: word(String.upcase(name), rest, token, before, state)
  end

  defp scan([{:quoted, name} = token | rest], before, state) do
    if map_key?(before, rest, state),
      do: scan(tl(rest), ?:, state),
      else: variable(name, rest, token, before, state)
  end

  defp scan([?( | after_open] = tokens, before, state) do
    case not function?(before) && Pattern.path(tokens) do
      {:ok, nodes, steps, rest} -> scan(rest, ?), pattern(nodes, steps, state))
      _ -> scan(after_open, ?(, open(state, ?())
    end
  end

  defp scan([?{ | rest], before, state) do
    kind = if subquery?(before), do: :query, else: :map
    scan(rest, ?{, open(state, kind))
  end

  defp scan([?[ | rest], _before, state), do: scan(rest, ?[, open(state, ?[))

  defp scan([c | rest], _before, state) when c in ~c")]}",
    do: scan(rest, c, %{state | open: Enum.drop(state.open, 1)})

  # A comma in the clause itself starts its next item.
  defp scan([?, | rest], _before, %{mode: {mode, depth}} = state)
       when mode in [:change, :delete] and length(state.open) == depth,
       do: item(rest, ?,, state)

  defp scan([token | rest], _before, state), do: scan(rest, token, state)

  # A name that is no key of a map: a keyword or a variable.
  defp word("UNION", rest, _token, _before, state), do: scan(rest, nil, finish(state))
  defp word("CALL", rest, token, _before, state), do: call(rest, token, state)
  defp word("DROP", rest, _token, _before, state), do: skip_statement(rest, state)

  defp word(keyword, rest, {:name, name} = token, before, state) do
    cond do
      keyword == "CREATE" and schema?(rest) -> skip_statement(rest, state)
      mode = @clauses[keyword] -> clause(mode, rest, token, state)
      keyword in @others -> scan(rest, token, %{state | mode: :read})
      true -> variable(name, rest, token, before, state)
    end
  end

  defp open(state, kind), do: %{state | open: [kind | state.open]}

  defp map_key?(before, [?: | _], %{open: [:map | _]}), do: before in [?{, ?,]
  defp map_key?(_before, _rest, _state), do: false

  # `count(n)` is a function, `MATCH (n)` is not.
  defp function?({:quoted, _}), do: true

  defp function?({:name, name}) do
    keyword = String.upcase(name)

    not (Map.has_key?(@clauses, keyword) or
           keyword in @others or keyword in ~w(CALL AND OR NOT XOR IN AS THEN ELSE WHEN CASE))
  end

  defp function?(_before), do: false

  defp subquery?({:name, name}), do: String.upcase(name) in @subqueries
  defp subquery?(before), do: before == ?)

  defp schema?([{:name, name} | _]), do: String.upcase(name) in @schema
  defp schema?(_rest), do: false

  defp skip_statement(tokens, state) do
    rest = Enum.drop_while(tokens, &(&1 != ?;))
    scan(rest, nil, state)
  end

  defp clause(mode, rest, _token, state) when mode in [:change, :delete],
    do: item(rest, nil, %{state | mode: {mode, length(state.open)}})

  defp clause(mode, rest, token, state), do: scan(rest, token, %{state | mode: mode})

  defp call([{_, _} | _] = rest, _token, state) do
    {name, rest} = dotted(rest, [])
    scan(rest, {:name, name}, find(%{state | mode: :read}, {:procedure, name}))
  end

  defp call(rest, token, state), do: scan(rest, token, %{state | mode: :read})

  defp dotted([{_, name}, ?. | [{_, _} | _] = rest], acc), do: dotted(rest, [name | acc])
  defp dotted([{_, name} | rest], acc), do: {Enum.join(Enum.reverse([name | acc]), "."), rest}

  ## Variables

  # An item of SET, REMOVE or DELETE: the variable it changes.
  defp item([{_, var} = token | rest], before, state) do
    case {rest, state.mode} do
      {[?., {_, property} | rest], {:change, _}} ->
        state = state |> find({:access, var, :write}) |> find({:property, var, property})
        scan(rest, token, state)

      {[?: | _], {:change, _}} ->
        {names, rest} = Pattern.names(rest)
        state = Enum.reduce(names, state, &find(&2, {:access, {:node, &1}, :write}))
        scan(rest, token, bind(state, var, :node, names))

      {[next | _], {:change, _}} when next in [?=, ?+] ->
        scan(rest, token, state |> find({:access, var, :write}) |> assigned(var, rest))

      {_, {:delete, _}} ->
        scan(rest, token, find(state, {:access, var, :write}))

      _ ->
        scan([token | rest], before, state)
    end
  end

  defp item(tokens, before, state), do: scan(tokens, before, state)

  # The keys of a map assigned as a whole: `SET n += {name: $name}`.
  defp assigned(state, var, tokens) do
    with [?{ | rest] <- Enum.drop_while(tokens, &(&1 in [?=, ?+])),
         {inner, _} <- Pattern.until(rest, ?}, 0, []) do
      Enum.reduce(Pattern.keys(inner), state, &find(&2, {:property, var, &1}))
    else
      _ -> state
    end
  end

  # A name in an expression: a property (`m.title`), a predicate
  # (`m:Movie`) or a new name (`WITH m AS movie`).
  defp variable(var, rest, token, before, state) do
    case rest do
      [?., {_, property} | rest] when before != ?. ->
        scan(rest, token, find(state, {:property, var, property}))

      [?: | _] when is_map_key(state.vars, var) ->
        {names, rest} = Pattern.names(rest)
        kind = kind(state, var)
        state = Enum.reduce(names, state, &find(&2, {:access, {kind, &1}, :read}))
        scan(rest, token, bind(state, var, kind, names))

      [{:name, as}, {_, name} | _] when before != ?) and as in ["AS", "as", "As"] ->
        scan(rest, token, put_in(state.aliases[name], var))

      _ ->
        scan(rest, token, state)
    end
  end

  defp kind(state, var) do
    if Enum.any?(state.vars[var], &match?({:relationship, _}, &1)),
      do: :relationship,
      else: :node
  end

  defp bind(state, nil, _kind, _names), do: state

  defp bind(state, var, kind, names) do
    names = MapSet.new(names, &{kind, &1})
    %{state | vars: Map.update(state.vars, var, names, &MapSet.union(&1, names))}
  end

  defp find(state, found), do: %{state | found: [found | state.found]}

  ## Patterns

  defp pattern(nodes, steps, state) do
    access = if state.mode == :write, do: :write, else: :read
    state = Enum.reduce(nodes, state, &part(&2, :node, &1, access))

    Enum.reduce(steps, state, fn {relationship, ends}, state ->
      state = part(state, :relationship, relationship, access)

      case ends do
        {from, to} ->
          Enum.reduce(relationship.names, state, &find(&2, {:ends, &1, owner(from), owner(to)}))

        nil ->
          state
      end
    end)
  end

  defp part(state, kind, part, access) do
    state = bind(state, part.var, kind, part.names)

    state =
      for name <- part.names,
          fact <- [
            {:access, {kind, name}, access}
            | Enum.map(part.properties, &{:property, {kind, name}, &1})
          ],
          reduce: state,
          do: (state -> find(state, fact))

    state =
      if part.names == [] and part.var != nil,
        do: Enum.reduce(part.properties, state, &find(&2, {:property, part.var, &1})),
        else: state

    if part.where == [],
      do: state,
      else: %{
        scan(part.where, nil, %{state | mode: :read, open: []})
        | mode: state.mode,
          open: state.open
      }
  end

  defp owner(%{names: [], var: var}), do: var
  defp owner(%{names: names}), do: Enum.map(names, &{:node, &1})

  ## Facts

  # Replaces the variables by what they stand for, at the end of a query,
  # and starts the next one without them.
  defp finish(state) do
    facts =
      Enum.flat_map(state.found, fn
        {:procedure, _} = fact ->
          [fact]

        {:ends, type, from, to} ->
          for {_, f} <- end_names(state, from),
              {_, t} <- end_names(state, to),
              f != nil or t != nil,
              do: {:ends, type, f, t}

        {fact, owner, value} ->
          for name <- names(state, owner), do: {fact, name, value}
      end)

    %{
      state
      | vars: %{},
        aliases: %{},
        found: [],
        facts: facts ++ state.facts,
        mode: :read,
        open: []
    }
  end

  defp end_names(state, owner) do
    case for({:node, _} = n <- names(state, owner), do: n) do
      [] -> [{:node, nil}]
      names -> names
    end
  end

  defp names(_state, nil), do: []
  defp names(_state, {_, _} = name), do: [name]
  defp names(_state, names) when is_list(names), do: names
  defp names(state, var), do: names(state, var, 5)

  # A name given to another one, a few times at most (`WITH a AS b`).
  defp names(state, var, left) do
    case state do
      %{vars: %{^var => names}} -> Enum.sort(names)
      %{aliases: %{^var => other}} when left > 0 -> names(state, other, left - 1)
      _ -> []
    end
  end
end

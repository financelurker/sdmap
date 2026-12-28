# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapSql.Uses do
  @moduledoc false
  # The tables a text writes (INSERT INTO, UPDATE, DELETE [FROM], MERGE INTO,
  # TRUNCATE) and reads (FROM, JOIN, USING of DELETE and MERGE, and further
  # names of a FROM list after a comma), by their names as written.
  #
  # One pass over the tokens keeps the previous word (`nil` at the start) and
  # a stack of scopes, one for the statement and one for each open
  # parenthesis:
  #
  #   * `select`: a statement that may have a FROM clause has begun; `false`
  #     in GRANT and REVOKE, whose FROM names a user
  #   * `list`: a FROM list is open
  #   * `using`: USING names a table
  #   * `ctes`: the names of WITH known here; `cte` is the one that the scope
  #     defines, `with` whether the next comma may begin another
  #
  # UPDATE and DELETE may name their table by an alias that only the FROM
  # clause after it tells, so it is looked up at the end.

  # The words before UPDATE or DELETE where it is no statement.
  @not_statement ~w(DO KEY FOR BEFORE AFTER OF OR ON GRANT REVOKE)
  # The clauses that end a FROM list.
  @list_end ~w(WHERE GROUP ORDER HAVING LIMIT OFFSET FETCH UNION INTERSECT EXCEPT MINUS
               WINDOW SET VALUES RETURNING FOR SELECT START CONNECT QUALIFY)
  # The words after a table that are not its alias.
  @not_alias @list_end ++ ~w(ON USING WITH JOIN INNER LEFT RIGHT FULL CROSS NATURAL STRAIGHT_JOIN)
  # The words of MySQL between a verb and its table.
  @modifiers ~w(LOW_PRIORITY DELAYED HIGH_PRIORITY QUICK IGNORE)
  @not_tables ~w(SELECT LATERAL UNNEST WITH WHERE)
  # Tables without content, to select an expression from.
  @dummies ~w(dual sys.dual sysibm.sysdummy1)

  @type found :: %{
          reads: [SdmapSql.path()],
          writes: [SdmapSql.path()],
          partial: [SdmapSql.path()]
        }

  @spec find(binary()) :: found()
  def find(text) do
    # An unknown part that goes on with a name, unlike one after a space.
    tokens =
      ~r/(?<=[\w"`\]])\{\}/ |> Regex.replace(text, <<0>>) |> SdmapSql.tokens()

    state = %{previous: nil, scopes: [scope(0)], next: 1}
    found = scan(tokens, state, [])
    aliases = for {:read, key, path, _} <- found, key != nil, into: %{}, do: {key, path}
    targets = for {:target, key, _, _} <- found, into: MapSet.new(), do: key

    reads =
      for {:read, key, path, open?} <- found,
          path != nil,
          key not in targets,
          SdmapSql.Schema.key(path) not in @dummies,
          do: {path, open?}

    writes =
      Enum.flat_map(found, fn
        {:write, path, open?} -> [{path, open?}]
        {:target, key, path, open?} -> for p <- [Map.get(aliases, key, path)], p, do: {p, open?}
        _ -> []
      end)

    whole = for {path, false} <- reads ++ writes, into: MapSet.new(), do: path

    %{
      reads: names(reads),
      writes: names(writes),
      partial: Enum.reject(names(reads ++ writes), &(&1 in whole))
    }
  end

  # The scan collects in reverse.
  defp names(found), do: found |> Enum.map(&elem(&1, 0)) |> Enum.reverse() |> Enum.uniq()

  defp scope(id),
    do: %{
      id: id,
      select: nil,
      list: false,
      using: false,
      ctes: %{},
      cte: nil,
      with: nil,
      recursive: false
    }

  defp scan([], _state, acc), do: acc

  defp scan([{:word, w} | rest], state, acc) do
    keyword = String.upcase(w)

    cond do
      keyword in @modifiers and state.previous in ~w(INSERT REPLACE UPDATE DELETE) ->
        scan(rest, state, acc)

      keyword == "CREATE" and state.previous == nil ->
        scan(after_events(rest), %{state | previous: keyword}, acc)

      keyword == "WITH" ->
        common_table(rest, state, acc)

      true ->
        {state, acc} = use_of(keyword, state.previous, rest, state, acc)
        state = if keyword in @list_end, do: put(state, :list, false), else: state
        scan(rest, %{state | previous: keyword}, acc)
    end
  end

  defp scan([{:punct, ?,} | rest], %{scopes: [%{list: true} | _]} = state, acc),
    do: scan(rest, %{state | previous: ","}, read(rest, state, acc))

  defp scan([{:punct, ?,} | rest], %{scopes: [%{with: :next} | _]} = state, acc),
    do: common_table(rest, state, acc)

  # `FROM (a JOIN b …)`, or a sub-query.
  defp scan([{:punct, ?(} | rest], %{previous: p} = state, acc)
       when p in ["FROM", "JOIN", ","] do
    state = %{open(state) | previous: "FROM"}

    if table_after(rest) == nil,
      do: scan(rest, state, acc),
      else: scan(rest, state |> put(:select, true) |> put(:list, true), read(rest, state, acc))
  end

  # The FROM of `TRIM(FROM name)` is no clause, that of `EXISTS (FROM Item)`
  # in HQL is.
  defp scan([{:punct, ?(} | rest], state, acc) do
    previous = if state.previous == "TRIM", do: "TRIM"
    scan(rest, %{open(state) | previous: previous}, acc)
  end

  defp scan([{:punct, ?)} | rest], %{scopes: [closed, scope | scopes]} = state, acc) do
    scope =
      if closed.cte,
        do: %{scope | ctes: Map.put(scope.ctes, closed.cte, true), with: :next},
        else: scope

    # The alias of a sub-query stands for no table of its own.
    acc = if scope.list, do: [{:read, {scope.id, name_of(rest)}, nil, false} | acc], else: acc
    scan(rest, %{state | previous: ")", scopes: [scope | scopes]}, acc)
  end

  defp scan([{:punct, ?;} | rest], state, acc),
    do: scan(rest, %{previous: nil, scopes: [scope(state.next)], next: state.next + 1}, acc)

  # An unknown start may be a SELECT.
  defp scan([{:punct, ?{} | rest], %{previous: nil} = state, acc),
    do: scan(rest, %{put(state, :select, true) | previous: "{"}, acc)

  defp scan([_ | rest], state, acc), do: scan(rest, %{state | previous: ""}, acc)

  defp open(state),
    do: %{state | scopes: [scope(state.next) | state.scopes], next: state.next + 1}

  defp put(%{scopes: [scope | scopes]} = state, key, value),
    do: %{state | scopes: [Map.put(scope, key, value) | scopes]}

  # `[RECURSIVE] name [(columns)] AS [[NOT] MATERIALIZED] (`. The name is
  # known after its query; in its query, if that is recursive, which without
  # the word shows by a UNION before the name.
  defp common_table(tokens, state, acc) do
    {recursive?, tokens} = recursive(tokens, state)

    with [{kind, name} | rest] when kind in [:word, :ident] <- tokens,
         [{:word, as} | rest] <- skip_columns(rest),
         "AS" <- String.upcase(as),
         [{:punct, ?(} | rest] <- skip_words(rest, ~w(NOT MATERIALIZED)) do
      name = String.downcase(name)
      state = state |> put(:with, nil) |> put(:recursive, recursive?) |> open() |> put(:cte, name)
      scan(rest, %{if(recursive?, do: define(state), else: state) | previous: nil}, acc)
    else
      _ -> scan(tokens, %{put(state, :with, nil) | previous: "WITH"}, acc)
    end
  end

  # The name that the scope defines is known in it from here on.
  defp define(%{scopes: [%{cte: nil} | _]} = state), do: state
  defp define(%{scopes: [%{cte: name} | _]} = state), do: put(state, :ctes, %{name => true})

  defp known?(state, [name]) do
    name = String.downcase(name)
    Enum.any?(state.scopes, &is_map_key(&1.ctes, name))
  end

  defp known?(_state, _path), do: false

  defp recursive([{:word, w} | rest] = tokens, state) do
    if String.upcase(w) == "RECURSIVE", do: {true, rest}, else: {recursive?(state), tokens}
  end

  defp recursive(tokens, state), do: {recursive?(state), tokens}
  defp recursive?(%{scopes: [scope | _]}), do: scope.recursive

  defp skip_columns([{:punct, ?(} | rest]), do: skip_columns(rest)
  defp skip_columns([{:punct, ?,} | rest]), do: skip_columns(rest)
  defp skip_columns([{:punct, ?)} | rest]), do: rest

  defp skip_columns([{kind, w} | rest] = tokens) when kind in [:word, :ident] do
    if String.upcase(w) == "AS", do: tokens, else: skip_columns(rest)
  end

  defp skip_columns(tokens), do: tokens

  # What a trigger waits for is no statement: `CREATE TRIGGER t AFTER INSERT,
  # DELETE ON orders`.
  defp after_events(tokens) do
    with {:ok, rest} <- after_word(tokens, "TRIGGER"),
         {:ok, rest} <- after_word(rest, "ON"),
         do: rest,
         else: (:error -> tokens)
  end

  defp after_word(tokens, word) do
    case Enum.drop_while(tokens, &(not (word?(&1, word) or ends?(&1)))) do
      [found | rest] -> if word?(found, word), do: {:ok, rest}, else: :error
      [] -> :error
    end
  end

  defp ends?({:word, w}), do: String.upcase(w) in ~w(AS TABLE VIEW)
  defp ends?(token), do: token in [{:punct, ?(}, {:punct, ?;}]
  defp word?({:word, w}, keyword), do: String.upcase(w) == keyword
  defp word?(_token, _keyword), do: false

  ## Keywords

  # What a keyword opens, and what it reads or writes.
  defp use_of("INTO", p, rest, state, acc) when p in ["INSERT", "MERGE", "REPLACE"] do
    state = if p == "MERGE", do: put(state, :using, true), else: state
    {state, write(rest, acc)}
  end

  # Not a statement: ON CONFLICT DO UPDATE, ON DUPLICATE KEY UPDATE, FOR
  # UPDATE, a trigger's BEFORE/AFTER UPDATE, INSERT OR UPDATE, GRANT UPDATE,
  # ON DELETE CASCADE.
  defp use_of(keyword, p, _rest, state, acc)
       when keyword in ["UPDATE", "DELETE", "TRUNCATE"] and p in @not_statement,
       do: {state, acc}

  # `THEN UPDATE SET` and `THEN DELETE` of MERGE name no table.
  defp use_of("UPDATE", _p, [{:word, w} | _] = rest, state, acc) do
    if String.upcase(w) in ["SET", "ON"],
      do: {state, acc},
      else:
        {state |> begin() |> put(:list, true),
         rest |> skip_words(["VERSIONED" | @modifiers]) |> target(state, acc)}
  end

  defp use_of("UPDATE", _p, rest, state, acc),
    do: {state |> begin() |> put(:list, true), target(rest, state, acc)}

  # DELETE [FROM] t, and the tables or aliases of MySQL's `DELETE a, b.*
  # FROM …`.
  defp use_of("DELETE", _p, rest, state, acc) do
    case skip_words(rest, @modifiers) do
      [{:word, w} | _] = rest ->
        if String.upcase(w) in ["FROM", "WHEN", "END"],
          do: {begin(state), acc},
          else: {begin(state), targets(rest, state, acc)}

      rest ->
        {begin(state), targets(rest, state, acc)}
    end
  end

  defp use_of("FROM", "DELETE", rest, state, acc),
    do: {put(state, :using, true), target(rest, state, acc)}

  # TRUNCATE [TABLE] name empties the table. A function call: TRUNCATE(n, 2).
  defp use_of("TRUNCATE", _p, rest, state, acc),
    do: {state, rest |> skip_words(~w(TABLE)) |> target(state, acc)}

  defp use_of("SELECT", _p, _rest, state, acc), do: {begin(state), acc}
  defp use_of("PERFORM", _p, _rest, state, acc), do: {begin(state), acc}

  defp use_of(k, nil, _rest, state, acc) when k in ~w(GRANT REVOKE),
    do: {put(state, :select, false), acc}

  defp use_of("UNION", _p, _rest, state, acc), do: {define(state), acc}

  # No clause: IS DISTINCT FROM, EXTRACT(year FROM created).
  defp use_of("FROM", "DISTINCT", _rest, state, acc), do: {state, acc}

  defp use_of("FROM", p, rest, %{scopes: [scope | _]} = state, acc) do
    if scope.select || (p in [nil, "FROM"] and scope.select == nil),
      do: {state |> put(:select, true) |> put(:list, true), read(rest, state, acc)},
      else: {state, acc}
  end

  defp use_of(k, _p, rest, %{scopes: [%{select: true} | _]} = state, acc)
       when k in ["JOIN", "STRAIGHT_JOIN"],
       do: {state, rest |> skip_words(~w(FETCH)) |> read(state, acc)}

  defp use_of("USING", _p, rest, %{scopes: [%{using: true} | _]} = state, acc),
    do: {state |> put(:using, false) |> put(:list, true), read(rest, state, acc)}

  defp use_of(_keyword, _p, _rest, state, acc), do: {state, acc}

  defp begin(%{scopes: [%{select: nil} | _]} = state), do: put(state, :select, true)
  defp begin(state), do: state

  ## Tables

  defp read(tokens, %{scopes: [scope | _]} = state, acc) do
    case table_after(tokens) do
      {path, open?, rest} ->
        key = {scope.id, name_of(rest) || path |> List.last() |> String.downcase()}
        [{:read, key, if(known?(state, path), do: nil, else: path), open?} | acc]

      nil ->
        acc
    end
  end

  defp write(tokens, acc) do
    case SdmapSql.qualified_name(tokens, []) do
      {:ok, path, rest} -> [{:write, path, open?(rest)} | acc]
      :error -> acc
    end
  end

  defp target(tokens, %{scopes: [scope | _]} = state, acc) do
    case table_after(tokens) do
      {[name] = path, open?, _} ->
        path = if known?(state, path), do: nil, else: path
        [{:target, {scope.id, String.downcase(name)}, path, open?} | acc]

      {path, open?, _} ->
        [{:write, path, open?} | acc]

      nil ->
        acc
    end
  end

  defp targets([name, {:punct, ?.}, {:punct, ?*} | rest], state, acc),
    do: targets([name | rest], state, acc)

  defp targets(tokens, state, acc) do
    acc = target(tokens, state, acc)

    case SdmapSql.qualified_name(tokens, []) do
      {:ok, _, [{:punct, ?,} | rest]} -> targets(rest, state, acc)
      _ -> acc
    end
  end

  # The name of a table, whether an unknown part goes on with it, and what
  # follows; not a function call or a keyword such as SELECT.
  defp table_after([{:word, w} | rest] = tokens) do
    case {String.upcase(w), rest} do
      {"ONLY", [{:punct, ?(} | rest]} -> named(rest)
      {"ONLY", rest} -> named(rest)
      _ -> named(tokens)
    end
  end

  defp table_after(tokens), do: named(tokens)

  defp named(tokens) do
    with {:ok, [first | _] = path, rest} <- SdmapSql.qualified_name(tokens, []),
         false <- match?([{:punct, ?(} | _], rest) or String.upcase(first) in @not_tables,
         do: {path, open?(rest), rest},
         else: (_ -> nil)
  end

  defp open?(rest), do: match?([{:punct, 0} | _], rest)

  # The alias after a table or a sub-query, in lower case.
  defp name_of(tokens) do
    case skip_words(tokens, ~w(AS)) do
      [{:ident, name} | _] -> String.downcase(name)
      [{:word, w} | _] -> if String.upcase(w) not in @not_alias, do: String.downcase(w)
      _ -> nil
    end
  end

  defp skip_words([{:word, w} | rest] = tokens, words),
    do: if(String.upcase(w) in words, do: skip_words(rest, words), else: tokens)

  defp skip_words(tokens, _words), do: tokens
end

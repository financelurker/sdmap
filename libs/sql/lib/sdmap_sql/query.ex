# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapSql.Query do
  @moduledoc """
  Reads what a query selects: the list of its outermost `SELECT`, the
  class of a JPQL constructor expression (`SELECT NEW x.Dto(…)`), and the
  names and aliases of its `FROM` clause and joins. It works for SQL and
  for JPQL and HQL, whose names are entity names and whose joins follow
  paths (`JOIN o.customer c`).

  Like `SdmapSql`, it is a tolerant reader of untrusted text: it never
  raises, and what it does not understand it leaves out.
  """

  @typedoc """
  A selected value: the paths it reads (`o.customer.name` as
  `["o", "customer", "name"]`, a column as `["first_name"]`), its alias,
  and, unless it is a single path, the expression as text, rebuilt from
  its tokens.
  """
  @type item :: %{
          paths: [SdmapSql.path()],
          alias: String.t() | nil,
          expression: String.t() | nil
        }

  @typedoc """
  What a query selects: the class of a constructor expression and its
  arguments as `items`, or else the selected values; the names of the
  `FROM` clause with their aliases, and the joined paths with theirs.
  """
  @type select :: %{
          constructor: String.t() | nil,
          items: [item()],
          from: [%{name: SdmapSql.path(), alias: String.t() | nil}],
          joins: [%{path: SdmapSql.path(), alias: String.t() | nil}]
        }

  @clause_end ~w(WHERE GROUP ORDER HAVING UNION INTERSECT EXCEPT LIMIT OFFSET WINDOW)
  @join_words ~w(LEFT RIGHT INNER OUTER CROSS FULL NATURAL)
  @not_paths ~w(AS DISTINCT CASE WHEN THEN ELSE END AND OR NOT NULL IS IN LIKE BETWEEN
                TRUE FALSE NEW ALL ANY SOME EXISTS ESCAPE MEMBER OF EMPTY TYPE TREAT KEY VALUE
                ENTRY INTERVAL)

  @doc ~S"""
  What the outermost `SELECT` of a query selects, or `nil` without one. A
  JPQL query that begins with `FROM` selects its entities: it has no `items`.

      iex> SdmapSql.Query.select("select new x.Dto(o.number, c.name) from Order o join o.customer c")
      %{
        constructor: "x.Dto",
        items: [
          %{paths: [["o", "number"]], alias: nil, expression: nil},
          %{paths: [["c", "name"]], alias: nil, expression: nil}
        ],
        from: [%{name: ["Order"], alias: "o"}],
        joins: [%{path: ["o", "customer"], alias: "c"}]
      }

      iex> SdmapSql.Query.select("SELECT first_name AS firstName, upper(last_name) last FROM people").items
      [
        %{paths: [["first_name"]], alias: "firstName", expression: nil},
        %{paths: [["last_name"]], alias: "last", expression: "upper(last_name)"}
      ]

      iex> SdmapSql.Query.select("from Order o where o.number = ?1")
      %{constructor: nil, items: [], from: [%{name: ["Order"], alias: "o"}], joins: []}
  """
  @spec select(binary()) :: select() | nil
  def select(text) when is_binary(text) do
    tokens = SdmapSql.tokens(text)

    case if(from?(tokens), do: tokens, else: after_select(tokens, 0)) do
      [_ | _] = rest ->
        {list, rest} = top_level_until(rest, ["FROM"], [])
        {constructor, items} = select_list(list)
        {from, joins} = from_clause(rest)
        %{constructor: constructor, items: items, from: from, joins: joins}

      _ ->
        nil
    end
  end

  @typedoc "The names of a `FROM` clause and its joins, with their aliases."
  @type sources :: %{
          from: [%{name: SdmapSql.path(), alias: String.t() | nil}],
          joins: [%{path: SdmapSql.path(), alias: String.t() | nil}]
        }

  @doc ~S"""
  The `FROM` clause and joins of every `SELECT` of a query, also of its
  sub-queries, in the order the `SELECT`s appear.

      iex> SdmapSql.Query.sources("select o from Order o where exists (select 1 from Item i join i.tags t where i.order = o)")
      [
        %{from: [%{name: ["Order"], alias: "o"}], joins: []},
        %{from: [%{name: ["Item"], alias: "i"}], joins: [%{path: ["i", "tags"], alias: "t"}]}
      ]
  """
  @spec sources(binary()) :: [sources()]
  def sources(text) when is_binary(text) do
    text
    |> SdmapSql.tokens()
    |> selects([])
    |> Enum.map(fn scope ->
      {_list, rest} = top_level_until(scope, ["FROM"], [])
      {from, joins} = from_clause(rest)
      %{from: from, joins: joins}
    end)
  end

  # The tokens of each SELECT up to the end of its parentheses.
  defp selects([], acc), do: Enum.reverse(acc)

  defp selects([{:word, w} | rest], acc) do
    if String.upcase(w) == "SELECT",
      do: selects(rest, [scope(rest, 0, []) | acc]),
      else: selects(rest, acc)
  end

  defp selects([_ | rest], acc), do: selects(rest, acc)

  defp scope([], _d, acc), do: Enum.reverse(acc)
  defp scope([{:punct, ?)} | _], 0, acc), do: Enum.reverse(acc)
  defp scope([{:punct, ?)} = t | rest], d, acc), do: scope(rest, d - 1, [t | acc])
  defp scope([{:punct, ?(} = t | rest], d, acc), do: scope(rest, d + 1, [t | acc])
  defp scope([t | rest], d, acc), do: scope(rest, d, [t | acc])

  defp from?([{:word, w} | _]), do: String.upcase(w) == "FROM"
  defp from?(_tokens), do: false

  # The tokens after the first SELECT outside parentheses.
  defp after_select([], _depth), do: nil
  defp after_select([{:punct, ?(} | rest], d), do: after_select(rest, d + 1)
  defp after_select([{:punct, ?)} | rest], d), do: after_select(rest, max(d - 1, 0))

  defp after_select([{:word, w} | rest], 0) do
    if String.upcase(w) == "SELECT", do: rest, else: after_select(rest, 0)
  end

  defp after_select([_ | rest], d), do: after_select(rest, d)

  # The tokens before one of the keywords outside parentheses, and the
  # rest from that keyword on.
  defp top_level_until(tokens, keywords, acc), do: until(tokens, keywords, 0, acc)

  defp until([], _keywords, _d, acc), do: {Enum.reverse(acc), []}

  defp until([{:word, w} = t | rest] = tokens, keywords, 0, acc) do
    if ends?(String.upcase(w), rest, keywords),
      do: {Enum.reverse(acc), tokens},
      else: until(rest, keywords, 0, [t | acc])
  end

  defp until([{:punct, ?(} = t | rest], keywords, d, acc),
    do: until(rest, keywords, d + 1, [t | acc])

  defp until([{:punct, ?)} = t | rest], keywords, d, acc),
    do: until(rest, keywords, max(d - 1, 0), [t | acc])

  defp until([t | rest], keywords, d, acc), do: until(rest, keywords, d, [t | acc])

  # GROUP and ORDER end a clause only before BY: `Order` may be an entity.
  defp ends?(word, rest, keywords) when word in ["GROUP", "ORDER"],
    do: word in keywords and match?([{:word, by} | _] when by in ["BY", "by", "By"], rest)

  defp ends?(word, _rest, keywords), do: word in keywords

  ## The select list

  defp select_list([]), do: {nil, []}

  defp select_list(tokens) do
    tokens = skip_distinct(tokens)

    with [{:word, new} | rest] <- tokens,
         "NEW" <- String.upcase(new),
         {:ok, class, [{:punct, ?(} | args]} <- name(rest, []),
         {:ok, inner} <- parenthesized(args, 0, []) do
      {Enum.join(class, "."), inner |> split_commas() |> Enum.map(&item/1)}
    else
      _ -> {nil, tokens |> split_commas() |> Enum.map(&item/1)}
    end
  end

  defp skip_distinct([{:word, w} | rest] = tokens) do
    if String.upcase(w) in ["DISTINCT", "ALL"], do: rest, else: tokens
  end

  defp skip_distinct(tokens), do: tokens

  defp item(tokens) do
    {value, alias} = split_alias(tokens)
    paths = paths(value, [])

    expression =
      case {paths, value} do
        {[path], _} -> if path_tokens?(value, path), do: nil, else: render(value)
        _ -> render(value)
      end

    %{paths: paths, alias: alias, expression: expression}
  end

  # `value AS alias`, or `value alias` after a name, a literal or a
  # parenthesis.
  defp split_alias(tokens) do
    case Enum.reverse(tokens) do
      [{kind, alias}, prev | value] when kind in [:word, :ident] ->
        if alias_of?(alias, kind, prev),
          do: {Enum.reverse(value_before(prev, value)), alias},
          else: {tokens, nil}

      _ ->
        {tokens, nil}
    end
  end

  defp alias_of?(_alias, _kind, {:word, w}) when w in ["AS", "as", "As", "aS"], do: true
  defp alias_of?(alias, kind, {k, _}) when k in [:word, :ident, :string], do: alias?(alias, kind)
  defp alias_of?(alias, kind, {:punct, ?)}), do: alias?(alias, kind)
  defp alias_of?(_alias, _kind, _prev), do: false

  defp value_before({:word, w}, value) when w in ["AS", "as", "As", "aS"], do: value
  defp value_before(prev, value), do: [prev | value]

  defp alias?(name, :ident), do: name != ""
  defp alias?(name, :word), do: not keyword?(name) and name =~ ~r/\A[A-Za-z_]/

  defp keyword?(word), do: String.upcase(word) in @not_paths

  # The paths in a value: names joined by dots that are not followed by a
  # parenthesis (a function) and are not keywords or numbers.
  defp paths([], acc), do: acc |> Enum.reverse() |> Enum.uniq()

  defp paths([{kind, _} | _] = tokens, acc) when kind in [:word, :ident] do
    {:ok, path, rest} = name(tokens, [])

    cond do
      match?([{:punct, ?(} | _], rest) -> paths(rest, acc)
      not name_start?(hd(tokens)) -> paths(rest, acc)
      true -> paths(rest, [path | acc])
    end
  end

  # After a parameter marker (`:status`), the name is no path.
  defp paths([{:punct, ?:}, {:word, _} | rest], acc), do: paths(rest, acc)
  defp paths([_ | rest], acc), do: paths(rest, acc)

  defp name_start?({:ident, _}), do: true
  defp name_start?({:word, w}), do: not keyword?(w) and w =~ ~r/\A[A-Za-z_]/

  defp path_tokens?(tokens, path), do: match?({:ok, ^path, []}, name(tokens, []))

  ## FROM and joins

  defp from_clause([{:word, _from} | rest]) do
    {clause, _} = top_level_until(rest, @clause_end, [])
    {roots, joins} = split_joins(clause)

    # A comma after a join starts another root: `JOIN o.items i, Customer c`.
    {joins, more} =
      joins
      |> Enum.map(&join_and_roots/1)
      |> Enum.unzip()

    from =
      for root <- split_commas(roots) ++ Enum.concat(more),
          root != [],
          {:ok, name, rest} <- [name(root, [])],
          do: %{name: name, alias: alias_after(rest)}

    joins =
      for join <- joins,
          {:ok, path, rest} <- [name(skip_fetch(join), [])],
          do: %{path: path, alias: alias_after(rest)}

    {from, joins}
  end

  defp from_clause(_tokens), do: {[], []}

  defp join_and_roots(tokens) do
    case split_commas(tokens) do
      [join | roots] -> {join, roots}
      [] -> {[], []}
    end
  end

  # The FROM list before the first join, and each join's tokens after JOIN.
  defp split_joins(tokens) do
    {roots, joins, _} =
      Enum.reduce(tokens, {[], [], 0}, fn
        {:punct, ?(} = t, acc ->
          push(t, acc, 1)

        {:punct, ?)} = t, acc ->
          push(t, acc, -1)

        {:word, w} = t, {roots, joins, 0} = acc ->
          join_word(String.upcase(w), t, acc, roots, joins)

        t, acc ->
          push(t, acc, 0)
      end)

    {Enum.reverse(roots), joins |> Enum.reverse() |> Enum.map(&Enum.reverse/1)}
  end

  defp join_word("JOIN", _t, _acc, roots, joins), do: {roots, [[] | joins], 0}
  defp join_word(w, _t, acc, _roots, _joins) when w in @join_words, do: acc
  defp join_word(_w, t, acc, _roots, _joins), do: push(t, acc, 0)

  defp push(t, {roots, [], d}, delta), do: {[t | roots], [], d + delta}
  defp push(t, {roots, [j | js], d}, delta), do: {roots, [[t | j] | js], d + delta}

  defp skip_fetch([{:word, w} | rest] = tokens),
    do: if(String.upcase(w) == "FETCH", do: rest, else: tokens)

  defp skip_fetch(tokens), do: tokens

  defp alias_after([{:word, as}, {kind, alias} | _]) when kind in [:word, :ident] do
    if String.upcase(as) == "AS", do: alias, else: alias_word(as)
  end

  defp alias_after([{:word, alias} | _]), do: alias_word(alias)
  defp alias_after([{:ident, alias} | _]), do: alias
  defp alias_after(_tokens), do: nil

  @not_aliases ~w(ON WITH USING WHERE)
  defp alias_word(word) do
    if String.upcase(word) in @not_aliases or keyword?(word), do: nil, else: word
  end

  ## Tokens

  defp name([{kind, part} | rest], acc) when kind in [:word, :ident] do
    case rest do
      [{:punct, ?.}, {k, _} | _] when k in [:word, :ident] -> name(tl(rest), [part | acc])
      _ -> {:ok, Enum.reverse([part | acc]), rest}
    end
  end

  defp name(_tokens, _acc), do: :error

  defp parenthesized([], _depth, _acc), do: :error
  defp parenthesized([{:punct, ?)} | _], 0, acc), do: {:ok, Enum.reverse(acc)}
  defp parenthesized([{:punct, ?)} = t | rest], d, acc), do: parenthesized(rest, d - 1, [t | acc])
  defp parenthesized([{:punct, ?(} = t | rest], d, acc), do: parenthesized(rest, d + 1, [t | acc])
  defp parenthesized([t | rest], d, acc), do: parenthesized(rest, d, [t | acc])

  defp split_commas(tokens) do
    {parts, current, _depth} =
      Enum.reduce(tokens, {[], [], 0}, fn
        {:punct, ?,}, {parts, current, 0} -> {[Enum.reverse(current) | parts], [], 0}
        {:punct, ?(} = t, {parts, current, d} -> {parts, [t | current], d + 1}
        {:punct, ?)} = t, {parts, current, d} -> {parts, [t | current], max(d - 1, 0)}
        t, {parts, current, d} -> {parts, [t | current], d}
      end)

    Enum.reverse([Enum.reverse(current) | parts]) |> Enum.reject(&(&1 == []))
  end

  # The tokens as text: names and literals apart, no space around dots,
  # after an opening or before a closing parenthesis and before a comma.
  defp render(tokens) do
    tokens
    |> Enum.map(&{&1, text(&1)})
    |> Enum.chunk_every(2, 1)
    |> Enum.map_join(fn
      [{_, text}] -> text
      [{left, text}, {right, _}] -> if space?(left, right), do: text <> " ", else: text
    end)
  end

  defp text({:word, w}), do: w
  defp text({:ident, i}), do: ~s("#{i}")
  defp text({:string, s}), do: "'" <> String.replace(s, "'", "''") <> "'"
  defp text({:punct, c}), do: <<c>>

  defp space?({:punct, ?.}, _), do: false
  defp space?(_, {:punct, ?.}), do: false
  defp space?({:punct, ?(}, _), do: false
  defp space?(_, {:punct, c}) when c in [?), ?,], do: false
  defp space?({k, _}, {:punct, ?(}) when k in [:word, :ident], do: false
  defp space?({:punct, ?:}, _), do: false
  defp space?({:punct, a}, {:punct, b}) when a not in [?,, ?)] and b != ?(, do: false
  defp space?(_, _), do: true
end

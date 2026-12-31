# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapSql do
  @moduledoc """
  Reads SQL schema files and migrations.

  `tables/1` finds the tables that a schema file creates: the `CREATE
  TABLE` statements of the dialects found in Spring Boot applications (H2,
  MySQL/MariaDB, PostgreSQL), each with its columns and their declared
  types, its primary key and the tables its foreign keys reference.

  `statements/1` reads the statements that change a schema, as migrations
  use them: `CREATE TABLE`, `ALTER TABLE` (`ADD`, `DROP` and `RENAME`
  columns, `RENAME TO`), `DROP TABLE`, and `CREATE [OR REPLACE] FUNCTION`
  and `PROCEDURE` with the tables their bodies read and write (bodies in
  PostgreSQL dollar quotes or string literals). `SdmapSql.Schema` applies
  them in order. Every other statement is ignored.

  This is a tolerant reader, not a validating parser: the input is untrusted,
  so it never raises, and a statement it does not understand is skipped.
  Comments (`--`, `#` in MySQL, `/* */`), string literals and quoted
  identifiers (`"x"`, `` `x` ``, `[x]`) are handled.
  """

  import SdmapSql.Tokens

  @typedoc "A table found in a schema file."
  @type table :: %{
          name: String.t(),
          schema: String.t() | nil,
          columns: [%{name: String.t(), type: String.t()}],
          primary_key: [String.t()],
          references: [String.t()]
        }

  @column_end ~w(NOT NULL DEFAULT PRIMARY REFERENCES UNIQUE CHECK AUTO_INCREMENT
                 AUTOINCREMENT GENERATED IDENTITY CONSTRAINT COLLATE COMMENT ON
                 AS SERIAL KEY CHARACTER CHARSET VISIBLE INVISIBLE)
  @table_constraints ~w(CONSTRAINT PRIMARY FOREIGN UNIQUE KEY INDEX CHECK FULLTEXT
                        SPATIAL EXCLUDE LIKE PERIOD)

  @doc ~S"""
  The namespace of an artifact's tables and routines (technology `sql`):
  the application, so that the databases of different applications never
  meet in one contract. It is the artifact's Maven `group:artifact`
  (without version, so it stays the same across releases), else the id of
  its source in the project's configuration, which the team chooses.

      iex> SdmapSql.namespace(%{source: "app", attributes: %{"group" => "io.sdmap", "artifact" => "shop"}})
      "io.sdmap:shop"

      iex> SdmapSql.namespace(%{source: "app", attributes: %{}})
      "app"
  """
  @spec namespace(%{source: String.t(), attributes: map()}) :: String.t()
  def namespace(%{attributes: %{"group" => g, "artifact" => a}})
      when is_binary(g) and is_binary(a) and g != "" and a != "",
      do: g <> ":" <> a

  def namespace(%{source: source}), do: source

  @doc ~S"""
  The applications whose databases an artifact's tables belong to, each as
  `{application, namespace}`: a module (a library JAR with entities or
  repositories) is used through the applications that bundle it, so its
  tables are theirs. An application bundles the artifact if one of its
  `library` elements has the artifact's content (`sha256`), as a JAR that
  a build without Maven coordinates puts into the application has, or
  its Maven group and artifact id (and its version, if both have one).
  Without such an application, the artifact is its own, with
  `namespace/1`. Sorted by namespace, then source.

      iex> lib = %{type: "library", parent: "boot", attributes: %{"group" => "g", "artifact" => "core"}}
      iex> boot = %{id: "boot", type: "artifact", source: "boot", attributes: %{"group" => "g", "artifact" => "app"}}
      iex> core = %{id: "core", type: "artifact", source: "core", attributes: %{"group" => "g", "artifact" => "core"}}
      iex> SdmapSql.homes(core, [boot, core, lib]) |> Enum.map(fn {a, ns} -> {a.id, ns} end)
      [{"boot", "g:app"}]
      iex> SdmapSql.homes(boot, [boot, core, lib]) |> Enum.map(fn {a, ns} -> {a.id, ns} end)
      [{"boot", "g:app"}]

      iex> lib = %{type: "library", parent: "boot", attributes: %{"sha256" => "1f"}}
      iex> boot = %{id: "boot", type: "artifact", source: "boot", attributes: %{"sha256" => "9c"}}
      iex> core = %{id: "core", type: "artifact", source: "core", attributes: %{"sha256" => "1f"}}
      iex> SdmapSql.homes(core, [boot, core, lib]) |> Enum.map(fn {a, ns} -> {a.id, ns} end)
      [{"boot", "boot"}]
  """
  @spec homes(map(), [map()]) :: [{map(), String.t()}]
  def homes(artifact, elements) do
    homes = bundling(artifact, elements)

    if homes == [],
      do: [{artifact, namespace(artifact)}],
      else: Enum.sort_by(homes, fn {home, ns} -> {ns, home.source} end)
  end

  @doc """
  The `homes/2` of each of the `artifacts` among the `elements`, by its source. Takes
  time by the number of the libraries, not for each artifact again.

      iex> lib = %{type: "library", parent: "boot", attributes: %{"sha256" => "1f"}}
      iex> boot = %{id: "boot", type: "artifact", source: "boot", attributes: %{"sha256" => "9c"}}
      iex> core = %{id: "core", type: "artifact", source: "core", attributes: %{"sha256" => "1f"}}
      iex> homes = SdmapSql.homes_by_source([boot, core], [boot, core, lib])
      iex> for {source, [{home, _namespace}]} <- Enum.sort(homes), do: {source, home.id}
      [{"boot", "boot"}, {"core", "boot"}]
  """
  @spec homes_by_source([map()], [map()]) :: %{String.t() => [{map(), String.t()}]}
  def homes_by_source(artifacts, elements) do
    hosts = for %{type: "artifact"} = e <- elements, into: %{}, do: {e.id, e}

    libraries =
      for(%{type: "library"} = e <- elements, name <- known_by(e), do: {name, e})
      |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))

    for artifact <- artifacts, into: %{} do
      same = artifact |> known_by() |> Enum.flat_map(&Map.get(libraries, &1, []))
      parents = for l <- same, host = hosts[l.parent], do: host
      {artifact.source, homes(artifact, same ++ parents)}
    end
  end

  # What `homes/2` knows an artifact or a library by.
  defp known_by(%{attributes: attributes}) do
    for name <- [attributes["sha256"], {attributes["group"], attributes["artifact"]}],
        name not in [nil, {nil, nil}],
        do: name
  end

  # The other artifacts with a library that is the artifact.
  defp bundling(artifact, elements) do
    artifacts = for %{type: "artifact"} = a <- elements, into: %{}, do: {a.id, a}
    coordinates = coordinates(artifact.attributes)
    digest = artifact.attributes["sha256"]

    for %{type: "library", parent: parent, attributes: attributes} <- elements,
        attributes["bundled"] != false,
        same?(attributes, digest, coordinates),
        home = artifacts[parent],
        home != nil and home.id != artifact.id,
        uniq: true,
        do: {home, namespace(home)}
  end

  # Whether a library is the artifact with this content and these
  # coordinates: by its content, or else by its coordinates.
  defp same?(%{"sha256" => digest}, digest, _coordinates) when is_binary(digest), do: true
  defp same?(_library, _digest, nil), do: false

  defp same?(library, _digest, {group, name, version}) do
    case coordinates(library) do
      {^group, ^name, v} -> v == nil or version == nil or v == version
      _other -> false
    end
  end

  defp coordinates(%{"group" => g, "artifact" => a} = attributes)
       when is_binary(g) and is_binary(a) and g != "" and a != "" do
    v = attributes["version"]
    {g, a, if(is_binary(v) and v != "", do: v)}
  end

  defp coordinates(_), do: nil

  @doc ~S"""
  The tables that a statement or query reads and writes, as names split at
  dots (as written, without duplicates, in order): `FROM` and `JOIN` read,
  and so do the further names of a `FROM` list (`FROM a, b`); `INSERT
  INTO`, `MERGE INTO`, `REPLACE INTO`, `UPDATE`, `DELETE FROM` and
  `TRUNCATE [TABLE]` write. An alias stands for its table (`UPDATE o SET …
  FROM orders o`). Names that stand for no table are left out: those that
  `WITH` defines, `dual`, and what follows `FROM` where that is no clause
  (`EXTRACT(year FROM created)`).

  It also works for JPQL and HQL, whose names are entity names: `DELETE`
  without `FROM`, `UPDATE VERSIONED` and `JOIN FETCH`. An `UPDATE` that is
  no statement (`ON CONFLICT DO UPDATE`, `ON DUPLICATE KEY UPDATE`, `FOR
  UPDATE`, a trigger's `BEFORE UPDATE`) writes nothing of its own.

  Parts that the text does not tell (`{}`, `%s`, …) are `{}` in the names:
  `orders_{}` may be any table whose name begins so. An unknown schema is left
  out. `open` says that the text does not tell how the statement begins, or
  nothing of the name of a table.

      iex> SdmapSql.uses("SELECT a.id FROM shop.orders a JOIN items i ON i.o = a.id")
      %{reads: [["shop", "orders"], ["items"]], writes: [], open: false}

      iex> SdmapSql.uses("delete from PurchaseOrder o where o.status = 'done'")
      %{reads: [], writes: [["PurchaseOrder"]], open: false}

      iex> SdmapSql.uses("delete PurchaseOrder where status = 'done'")
      %{reads: [], writes: [["PurchaseOrder"]], open: false}

      iex> SdmapSql.uses("select o from PurchaseOrder o, Customer c where o.customer = c")
      %{reads: [["PurchaseOrder"], ["Customer"]], writes: [], open: false}

      iex> SdmapSql.uses("TRUNCATE TABLE shop.audit_log")
      %{reads: [], writes: [["shop", "audit_log"]], open: false}

      iex> SdmapSql.uses("WITH open AS (SELECT * FROM orders) SELECT * FROM open, log_{}")
      %{reads: [["orders"], ["log_{}"]], writes: [], open: false}

      iex> SdmapSql.uses("delete from {} where id in (select id from {}.orders)")
      %{reads: [["orders"]], writes: [], open: true}
  """
  @spec uses(binary()) :: %{reads: [path()], writes: [path()], open: boolean()}
  def uses(text) when is_binary(text), do: SdmapSql.Uses.find(text)

  @doc "Returns the tables created in `content`, in the order they appear."
  @spec tables(binary()) :: [table()]
  def tables(content) when is_binary(content) do
    content
    |> tokens()
    |> split_statements()
    |> Enum.flat_map(&create_table/1)
  end

  @typedoc "A name as written, split at dots: `[schema, name]` or `[name]`."
  @type path :: [String.t()]

  @typedoc "A change to a table's columns."
  @type alteration ::
          {:add_column, %{name: String.t(), type: String.t()}}
          | {:drop_column, String.t()}
          | {:rename_column, String.t(), String.t()}
          | {:rename_table, String.t()}

  @typedoc "A stored function or procedure and the tables its body reads and writes."
  @type routine :: %{
          name: String.t(),
          schema: String.t() | nil,
          kind: :function | :procedure,
          reads: [path()],
          writes: [path()]
        }

  @typedoc "A statement that changes a schema."
  @type statement ::
          {:create_table, table()}
          | {:alter_table, path(), [alteration()]}
          | {:drop_table, [path()]}
          | {:create_routine, routine()}
          | {:drop_routine, path()}

  @doc """
  The statements in `content` that change a schema, in order (see the
  module documentation); other statements are left out.
  """
  @spec statements(binary()) :: [statement()]
  def statements(content) when is_binary(content) do
    content
    |> tokens()
    |> split_statements()
    |> Enum.flat_map(&statement/1)
  end

  defp statement([{:word, w} | rest] = tokens) do
    case {String.upcase(w), rest} do
      {"CREATE", _} -> create(tokens)
      {"ALTER", [{:word, t} | more]} -> if upcase?(t, "TABLE"), do: alter_table(more), else: []
      {"DROP", [{:word, t} | more]} -> drop(String.upcase(t), more)
      _ -> []
    end
  end

  defp statement(_tokens), do: []

  defp upcase?(word, keyword), do: String.upcase(word) == keyword

  defp create(tokens) do
    case create_table(tokens) do
      [table] -> [{:create_table, table}]
      [] -> create_routine(tl(tokens))
    end
  end

  ## Routines

  defp create_routine(tokens) do
    with {:ok, kind, rest} <- routine_keyword(tokens),
         {:ok, path, [{:punct, ?(} | rest]} <- qualified_name(rest, []),
         {:ok, _params} <- parenthesized(rest) do
      body = for {:string, text} <- rest, do: text
      found = Enum.map(body, &uses/1)
      {schema, name} = split_path(path)

      [
        {:create_routine,
         %{
           name: name,
           schema: schema,
           kind: kind,
           reads: found |> Enum.flat_map(& &1.reads) |> Enum.uniq() |> Enum.sort(),
           writes: found |> Enum.flat_map(& &1.writes) |> Enum.uniq() |> Enum.sort()
         }}
      ]
    else
      _ -> []
    end
  end

  # [OR REPLACE] FUNCTION | PROCEDURE
  defp routine_keyword([{:word, w} | rest]) do
    case String.upcase(w) do
      "FUNCTION" -> {:ok, :function, rest}
      "PROCEDURE" -> {:ok, :procedure, rest}
      m when m in ~w(OR REPLACE) -> routine_keyword(rest)
      _ -> :error
    end
  end

  defp routine_keyword(_tokens), do: :error

  ## Alterations

  defp alter_table(tokens) do
    case qualified_name(skip_words(tokens, ~w(IF EXISTS ONLY)), []) do
      {:ok, path, rest} ->
        case Enum.flat_map(split_top_level(rest), &alteration/1) do
          [] -> []
          changes -> [{:alter_table, path, changes}]
        end

      :error ->
        []
    end
  end

  defp alteration([{:word, w} | rest]) do
    case String.upcase(w) do
      "ADD" -> add_column(skip_words(rest, ~w(COLUMN IF NOT EXISTS)))
      "DROP" -> drop_column(skip_words(rest, ~w(COLUMN IF EXISTS)))
      "RENAME" -> rename(rest)
      _ -> []
    end
  end

  defp alteration(_tokens), do: []

  defp add_column([{kind, name} | rest]) when kind in [:word, :ident] do
    if kind == :word and String.upcase(name) in @table_constraints do
      []
    else
      {type_tokens, _} = Enum.split_while(rest, &(not column_end?(&1)))
      [{:add_column, %{name: name, type: render(type_tokens)}}]
    end
  end

  defp add_column(_tokens), do: []

  defp drop_column([{kind, name} | _]) when kind in [:word, :ident] do
    if kind == :word and String.upcase(name) in @table_constraints,
      do: [],
      else: [{:drop_column, name}]
  end

  defp drop_column(_tokens), do: []

  defp rename([{:word, w}, {kind, new} | _] = tokens) when kind in [:word, :ident] do
    if upcase?(w, "TO"), do: [{:rename_table, new}], else: rename_column(tokens)
  end

  defp rename(tokens), do: rename_column(tokens)

  defp rename_column(tokens) do
    case skip_words(tokens, ~w(COLUMN)) do
      [{k1, old}, {:word, to}, {k2, new} | _]
      when k1 in [:word, :ident] and k2 in [:word, :ident] ->
        if upcase?(to, "TO"), do: [{:rename_column, old, new}], else: []

      _ ->
        []
    end
  end

  ## Drops

  defp drop("TABLE", tokens) do
    paths =
      for part <- tokens |> skip_words(~w(IF EXISTS)) |> split_top_level(),
          {:ok, path, _} <- [qualified_name(part, [])],
          do: path

    if paths == [], do: [], else: [{:drop_table, paths}]
  end

  defp drop(kind, tokens) when kind in ["FUNCTION", "PROCEDURE"] do
    case qualified_name(skip_words(tokens, ~w(IF EXISTS)), []) do
      {:ok, path, _} -> [{:drop_routine, path}]
      :error -> []
    end
  end

  defp drop(_kind, _tokens), do: []

  defp split_path(path) do
    case Enum.split(path, -1) do
      {[], [name]} -> {nil, name}
      {schema, [name]} -> {Enum.join(schema, "."), name}
    end
  end

  ## Tokens

  # Tokens are {:word, text}, {:ident, text} (quoted identifier),
  # {:string, text} (a literal or a dollar-quoted text),
  # or {:punct, char}.
  @doc false
  @spec tokens(binary()) :: [{:word | :ident | :string, String.t()} | {:punct, byte()}]
  def tokens(content), do: tokenize(content, [])

  defp tokenize(<<>>, acc), do: Enum.reverse(acc)

  defp tokenize(<<"--", rest::binary>>, acc), do: tokenize(skip_line(rest), acc)
  defp tokenize(<<"#", rest::binary>>, acc), do: tokenize(skip_line(rest), acc)
  defp tokenize(<<"/*", rest::binary>>, acc), do: tokenize(skip_block(rest), acc)

  defp tokenize(<<?', rest::binary>>, acc) do
    {text, rest} = take_quoted(rest, ?', [])
    tokenize(rest, [{:string, text} | acc])
  end

  # PostgreSQL dollar quotes: $$…$$ or $tag$…$tag$.
  defp tokenize(<<?$, rest::binary>> = bin, acc) do
    case dollar_body(rest) do
      {:ok, text, rest} -> tokenize(rest, [{:string, text} | acc])
      :error -> tokenize(binary_part(bin, 1, byte_size(bin) - 1), [{:punct, ?$} | acc])
    end
  end

  defp tokenize(<<?", rest::binary>>, acc), do: quoted_ident(rest, ?", acc)
  defp tokenize(<<?`, rest::binary>>, acc), do: quoted_ident(rest, ?`, acc)
  defp tokenize(<<?[, rest::binary>>, acc), do: quoted_ident(rest, ?], acc)

  defp tokenize(<<c, rest::binary>>, acc) when c in [?\s, ?\t, ?\r, ?\n, ?\f, ?\v],
    do: tokenize(rest, acc)

  defp tokenize(<<c, _::binary>> = bin, acc)
       when c in ?a..?z or c in ?A..?Z or c in ?0..?9 or c == ?_ or c >= 128 do
    {word, rest} = take_word(bin, 0)
    tokenize(rest, [{:word, word} | acc])
  end

  defp tokenize(<<c, rest::binary>>, acc), do: tokenize(rest, [{:punct, c} | acc])

  defp take_word(bin, n) do
    case bin do
      <<_::binary-size(^n), c, _::binary>>
      when c in ?a..?z or c in ?A..?Z or c in ?0..?9 or c in [?_, ?$] or c >= 128 ->
        take_word(bin, n + 1)

      _ ->
        <<word::binary-size(^n), rest::binary>> = bin
        {word, rest}
    end
  end

  defp quoted_ident(bin, close, acc) do
    case :binary.match(bin, <<close>>) do
      {pos, 1} ->
        <<name::binary-size(^pos), _, rest::binary>> = bin
        tokenize(rest, [{:ident, name} | acc])

      :nomatch ->
        Enum.reverse(acc)
    end
  end

  defp skip_line(bin) do
    case :binary.match(bin, "\n") do
      {pos, 1} -> binary_part(bin, pos + 1, byte_size(bin) - pos - 1)
      :nomatch -> <<>>
    end
  end

  defp skip_block(bin) do
    case :binary.match(bin, "*/") do
      {pos, 2} -> binary_part(bin, pos + 2, byte_size(bin) - pos - 2)
      :nomatch -> <<>>
    end
  end

  # A quote inside a literal is doubled (''), or escaped with a backslash in
  # MySQL.
  defp take_quoted(<<>>, _q, acc), do: {IO.iodata_to_binary(Enum.reverse(acc)), <<>>}
  defp take_quoted(<<?\\, c, rest::binary>>, q, acc), do: take_quoted(rest, q, [c | acc])
  defp take_quoted(<<q, q, rest::binary>>, q, acc), do: take_quoted(rest, q, [q | acc])

  defp take_quoted(<<q, rest::binary>>, q, acc),
    do: {IO.iodata_to_binary(Enum.reverse(acc)), rest}

  defp take_quoted(<<c, rest::binary>>, q, acc), do: take_quoted(rest, q, [c | acc])

  # After the first `$`: the tag up to the next `$`, then the text up to
  # the same delimiter.
  defp dollar_body(bin) do
    with {pos, 1} <- :binary.match(bin, "$"),
         tag = binary_part(bin, 0, pos),
         true <- Regex.match?(~r/\A[A-Za-z_][A-Za-z0-9_]*\z|\A\z/, tag),
         rest = binary_part(bin, pos + 1, byte_size(bin) - pos - 1),
         delimiter = "$" <> tag <> "$",
         {end_pos, _} <- :binary.match(rest, delimiter) do
      after_pos = end_pos + byte_size(delimiter)

      {:ok, binary_part(rest, 0, end_pos),
       binary_part(rest, after_pos, byte_size(rest) - after_pos)}
    else
      _ -> :error
    end
  end

  ## Statements

  defp split_statements(tokens) do
    tokens
    |> Enum.chunk_by(&(&1 == {:punct, ?;}))
    |> Enum.reject(&(&1 == [{:punct, ?;}] or match?([{:punct, ?;} | _], &1)))
  end

  defp create_table(tokens) do
    with [{:word, w} | rest] <- tokens,
         "CREATE" <- String.upcase(w),
         {:ok, rest} <- table_keyword(rest),
         rest = skip_if_not_exists(rest),
         {:ok, path, [{:punct, ?(} | rest]} <- qualified_name(rest, []),
         {:ok, body} <- parenthesized(rest) do
      [table(path, split_top_level(body))]
    else
      _ -> []
    end
  end

  # CREATE [OR REPLACE] [GLOBAL|LOCAL] [TEMPORARY|TEMP] [CACHED|MEMORY]
  # [UNLOGGED] TABLE
  defp table_keyword([{:word, w} | rest]) do
    case String.upcase(w) do
      "TABLE" ->
        {:ok, rest}

      m when m in ~w(OR REPLACE GLOBAL LOCAL TEMPORARY TEMP CACHED MEMORY UNLOGGED) ->
        table_keyword(rest)

      _ ->
        :error
    end
  end

  defp table_keyword(_), do: :error

  defp skip_if_not_exists([{:word, a}, {:word, b}, {:word, c} | rest] = tokens) do
    if Enum.map([a, b, c], &String.upcase/1) == ~w(IF NOT EXISTS), do: rest, else: tokens
  end

  defp skip_if_not_exists(tokens), do: tokens

  @doc false
  @spec qualified_name([tuple()], [String.t()]) :: {:ok, path(), [tuple()]} | :error
  def qualified_name([name | rest], acc) when elem(name, 0) in [:word, :ident] do
    case rest do
      [{:punct, ?.} | more] -> qualified_name(more, [elem(name, 1) | acc])
      _ -> {:ok, Enum.reverse([elem(name, 1) | acc]), rest}
    end
  end

  def qualified_name(_tokens, _acc), do: :error

  defp split_top_level(tokens) do
    {parts, current, _depth} =
      Enum.reduce(tokens, {[], [], 0}, fn
        {:punct, ?,}, {parts, current, 0} -> {[Enum.reverse(current) | parts], [], 0}
        {:punct, ?(} = t, {parts, current, d} -> {parts, [t | current], d + 1}
        {:punct, ?)} = t, {parts, current, d} -> {parts, [t | current], d - 1}
        t, {parts, current, d} -> {parts, [t | current], d}
      end)

    Enum.reverse([Enum.reverse(current) | parts]) |> Enum.reject(&(&1 == []))
  end

  ## Table definitions

  defp table(path, definitions) do
    {schema, name} = split_path(path)

    acc =
      Enum.reduce(definitions, %{columns: [], primary_key: [], references: []}, &definition/2)

    %{
      name: name,
      schema: schema,
      columns: Enum.reverse(acc.columns),
      primary_key: Enum.uniq(acc.primary_key),
      references: acc.references |> Enum.uniq() |> Enum.sort()
    }
  end

  defp definition([{kind, first} | rest] = tokens, acc) when kind in [:word, :ident] do
    if kind == :word and String.upcase(first) in @table_constraints,
      do: table_constraint(tokens, acc),
      else: column(first, rest, acc)
  end

  defp definition(_tokens, acc), do: acc

  defp column(name, tokens, acc) do
    {type_tokens, constraints} = Enum.split_while(tokens, &(not column_end?(&1)))
    pk? = keyword_pair?(constraints, "PRIMARY", "KEY")

    %{
      acc
      | columns: [%{name: name, type: render(type_tokens)} | acc.columns],
        primary_key: if(pk?, do: acc.primary_key ++ [name], else: acc.primary_key),
        references: referenced(constraints) ++ acc.references
    }
  end

  defp column_end?({:word, w}), do: String.upcase(w) in @column_end
  defp column_end?(_), do: false

  defp table_constraint(tokens, acc) do
    pk =
      case drop_until_pair(tokens, "PRIMARY", "KEY") do
        [{:punct, ?(} | rest] -> rest |> Enum.take_while(&(&1 != {:punct, ?)})) |> names()
        _ -> []
      end

    %{acc | primary_key: acc.primary_key ++ pk, references: referenced(tokens) ++ acc.references}
  end

  defp referenced(tokens) do
    case Enum.drop_while(tokens, &(not word?(&1, "REFERENCES"))) do
      [_ | rest] ->
        case qualified_name(rest, []) do
          {:ok, path, _} -> [List.last(path)]
          :error -> []
        end

      [] ->
        []
    end
  end

  defp keyword_pair?(tokens, a, b), do: drop_until_pair(tokens, a, b) != :none

  defp drop_until_pair([x, y | rest], a, b) do
    if word?(x, a) and word?(y, b), do: rest, else: drop_until_pair([y | rest], a, b)
  end

  defp drop_until_pair(_tokens, _a, _b), do: :none

  defp word?({:word, w}, keyword), do: String.upcase(w) == keyword
  defp word?(_token, _keyword), do: false

  defp names(tokens), do: for({kind, n} <- tokens, kind in [:word, :ident], do: n)

  # Renders the tokens of a type as SQL text: words separated by spaces,
  # punctuation attached, such as `INT(4) UNSIGNED` or `NUMERIC(10, 2)`.
  defp render(tokens) do
    tokens
    |> Enum.reduce("", fn
      {:word, w}, acc -> join_word(acc, String.upcase(w))
      {:ident, w}, acc -> join_word(acc, w)
      {:punct, c}, acc -> acc <> <<c>>
      {:string, _}, acc -> join_word(acc, "'…'")
    end)
    |> String.replace(",", ", ")
  end

  defp join_word("", word), do: word

  defp join_word(acc, word) do
    if String.ends_with?(acc, ["(", ","]), do: acc <> word, else: acc <> " " <> word
  end
end

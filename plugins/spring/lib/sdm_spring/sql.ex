# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmSpring.Sql do
  @moduledoc """
  Finds the tables that a SQL schema file creates.

  Reads the `CREATE TABLE` statements of the dialects found in Spring Boot
  applications (H2, MySQL/MariaDB, PostgreSQL) and ignores every other
  statement. For each table it returns its columns with their declared types,
  its primary key and the tables its foreign keys reference.

  This is a tolerant reader, not a validating parser: the input is untrusted,
  so it never raises, and a statement it does not understand is skipped.
  Comments (`--`, `#` in MySQL, `/* */`), string literals and quoted
  identifiers (`"x"`, `` `x` ``, `[x]`) are handled.
  """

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

  @doc "Returns the tables created in `content`, in the order they appear."
  @spec tables(binary()) :: [table()]
  def tables(content) when is_binary(content) do
    content
    |> tokens()
    |> statements()
    |> Enum.flat_map(&create_table/1)
  end

  ## Tokens

  # Tokens are {:word, text}, {:ident, text} (quoted identifier), :string,
  # or {:punct, char}.
  defp tokens(content), do: tokenize(content, [])

  defp tokenize(<<>>, acc), do: Enum.reverse(acc)

  defp tokenize(<<"--", rest::binary>>, acc), do: tokenize(skip_line(rest), acc)
  defp tokenize(<<"#", rest::binary>>, acc), do: tokenize(skip_line(rest), acc)
  defp tokenize(<<"/*", rest::binary>>, acc), do: tokenize(skip_block(rest), acc)

  defp tokenize(<<?', rest::binary>>, acc), do: tokenize(skip_quoted(rest, ?'), [:string | acc])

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
  defp skip_quoted(<<>>, _q), do: <<>>
  defp skip_quoted(<<?\\, _, rest::binary>>, q), do: skip_quoted(rest, q)
  defp skip_quoted(<<q, q, rest::binary>>, q), do: skip_quoted(rest, q)
  defp skip_quoted(<<q, rest::binary>>, q), do: rest
  defp skip_quoted(<<_, rest::binary>>, q), do: skip_quoted(rest, q)

  ## Statements

  defp statements(tokens) do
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
         {:ok, body} <- parenthesized(rest, 0, []) do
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

  defp qualified_name([name | rest], acc) when elem(name, 0) in [:word, :ident] do
    case rest do
      [{:punct, ?.} | more] -> qualified_name(more, [elem(name, 1) | acc])
      _ -> {:ok, Enum.reverse([elem(name, 1) | acc]), rest}
    end
  end

  defp qualified_name(_tokens, _acc), do: :error

  # The tokens up to the parenthesis that closes the one already read.
  defp parenthesized([], _depth, _acc), do: :error
  defp parenthesized([{:punct, ?)} | _], 0, acc), do: {:ok, Enum.reverse(acc)}

  defp parenthesized([{:punct, ?)} = t | rest], depth, acc),
    do: parenthesized(rest, depth - 1, [t | acc])

  defp parenthesized([{:punct, ?(} = t | rest], depth, acc),
    do: parenthesized(rest, depth + 1, [t | acc])

  defp parenthesized([t | rest], depth, acc), do: parenthesized(rest, depth, [t | acc])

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
    {schema, name} =
      case Enum.split(path, -1) do
        {[], [name]} -> {nil, name}
        {schema, [name]} -> {Enum.join(schema, "."), name}
      end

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
      :string, acc -> join_word(acc, "'…'")
    end)
    |> String.replace(",", ", ")
  end

  defp join_word("", word), do: word

  defp join_word(acc, word) do
    if String.ends_with?(acc, ["(", ","]), do: acc <> word, else: acc <> " " <> word
  end
end

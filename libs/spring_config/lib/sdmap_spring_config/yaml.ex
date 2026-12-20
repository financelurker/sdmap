# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapSpringConfig.Yaml do
  @moduledoc """
  Reads the configuration keys of a Spring Boot YAML file
  (`application.yml`) and, for `entries/1`, their single-line scalar
  values.

  This is not a general YAML parser. It reads the block mappings that
  Spring configuration files are made of, line by line, and joins nested
  keys with dots as Spring does (`server:` / `port: 8080` is
  `server.port`). Documents separated by `---` are read one after the
  other. A key whose value is a sequence or a flow collection (`[...]`,
  `{...}`) is recorded as it is, without indexes or nested keys. `keys/1`
  never reads values. `entries/1` reads a value only if it is a plain or
  quoted scalar on the key's own line; sequences, flow collections, block
  scalars (`|`, `>`), aliases and scalars continued on further lines have
  no value.

  Content is untrusted. Nothing is resolved or evaluated: tags are
  ignored, aliases are not followed, and merge keys (`<<`) are reported
  instead of merged. Nesting deeper than 64 levels, complex keys (`?`),
  tabs used for indentation and lines that are not understood are
  reported with their line number and skipped; the rest of the file is
  still read.
  """

  @max_depth 64

  @typedoc "A line that was skipped, with why."
  @type problem :: {pos_integer(), :merge_key | :complex_key | :tab_indent | :too_deep | :unknown}

  @doc """
  The keys of a YAML file, sorted and without duplicates, and the lines it
  skipped.

      iex> SdmapSpringConfig.Yaml.keys("server:\\n  port: 8080\\nspring:\\n  datasource:\\n    url: x # db\\n")
      {["server.port", "spring.datasource.url"], []}
      iex> SdmapSpringConfig.Yaml.keys("a:\\n  - x\\n  - y\\nb: [1, 2]\\n---\\nc: |\\n  text: no\\n")
      {["a", "b", "c"], []}
  """
  @spec keys(binary()) :: {[String.t()], [problem()]}
  def keys(content) do
    state = read(content)
    keys = for({key, _value, _doc} <- state.keys, do: key) |> Enum.uniq() |> Enum.sort()
    {keys, problems(state)}
  end

  @typedoc """
  An entry of a YAML file: its key, its scalar value or `nil`, and the
  number of its document in the file, from 0.
  """
  @type entry :: %{key: String.t(), value: String.t() | nil, document: non_neg_integer()}

  @doc ~S"""
  The entries of a YAML file in the order of the file, and the lines it
  skipped. Values may hold secrets: callers MUST NOT record them.

      iex> SdmapSpringConfig.Yaml.entries("a:\n  b: 'x # y' # c\n  c: [1]\n---\nd: \"q\\\"\" \ne: ~\n")
      {[
         %{key: "a.b", value: "x # y", document: 0},
         %{key: "a.c", value: nil, document: 0},
         %{key: "d", value: "q\"", document: 1},
         %{key: "e", value: nil, document: 1}
       ], []}
  """
  @spec entries(binary()) :: {[entry()], [problem()]}
  def entries(content) do
    state = read(content)

    entries =
      for {key, value, doc} <- Enum.reverse(state.keys),
          do: %{key: key, value: scalar(value), document: doc}

    {entries, problems(state)}
  end

  defp read(content) do
    content
    |> String.replace("\r\n", "\n")
    |> String.split(["\n", "\r"])
    |> Enum.with_index(1)
    |> Enum.reduce(%{stack: [], skip: nil, keys: [], problems: [], doc: 0}, &line/2)
  end

  defp problems(state), do: state.problems |> Enum.reverse() |> Enum.uniq()

  defp line({text, n}, state) do
    {indent, rest} = indentation(text)
    content = String.trim_trailing(rest)

    cond do
      blank?(content) -> state
      separator?(text) -> %{state | stack: [], skip: nil, doc: state.doc + 1}
      state.skip != nil and indent > state.skip -> continued(state)
      String.starts_with?(content, "\t") -> problem(%{state | skip: nil}, n, :tab_indent)
      true -> entry(content, indent, n, %{state | skip: nil})
    end
  end

  defp indentation(text) do
    rest = String.trim_leading(text, " ")
    {byte_size(text) - byte_size(rest), rest}
  end

  defp blank?(content), do: content == "" or String.starts_with?(content, "#")

  defp separator?(text) do
    Regex.match?(~r/\A(?:---|\.\.\.)(?:\s.*)?\z/, String.trim_trailing(text)) or
      String.starts_with?(text, "%")
  end

  # A sequence item belongs to the nearest open key at or above its
  # indentation (YAML allows `key:` and `- item` at the same indentation).
  defp entry("-" <> _ = content, indent, n, state) do
    if content == "-" or String.starts_with?(content, "- ") or String.starts_with?(content, "-\t") do
      stack = Enum.drop_while(state.stack, fn {i, _} -> i > indent end)
      state = %{state | stack: stack, skip: indent}

      case stack do
        [{_, path} | _] -> record(state, path, nil)
        [] -> state
      end
    else
      mapping(content, indent, n, state)
    end
  end

  defp entry("?" <> _, indent, n, state), do: problem(%{state | skip: indent}, n, :complex_key)

  # The value of a complex key, already reported with its key.
  defp entry(":" <> _, indent, _n, state), do: %{state | skip: indent}
  defp entry(content, indent, n, state), do: mapping(content, indent, n, state)

  defp mapping(content, indent, n, state) do
    stack = Enum.drop_while(state.stack, fn {i, _} -> i >= indent end)
    state = %{state | stack: stack}

    case split_key(content) do
      {:ok, "<<", _value} ->
        problem(%{state | skip: indent}, n, :merge_key)

      {:ok, key, value} ->
        path = join(parent_path(stack), key)

        cond do
          length(stack) >= @max_depth -> problem(%{state | skip: indent}, n, :too_deep)
          open?(value) -> %{state | stack: [{indent, path} | stack]}
          true -> record(%{state | skip: indent}, path, value)
        end

      :error ->
        problem(%{state | skip: indent}, n, :unknown)
    end
  end

  defp parent_path([{_, path} | _]), do: path
  defp parent_path([]), do: nil

  defp join(nil, key), do: key
  defp join(parent, "[" <> _ = key), do: parent <> key
  defp join(parent, key), do: parent <> "." <> key

  defp record(state, path, value), do: %{state | keys: [{path, value, state.doc} | state.keys]}

  # A line below a recorded key: its value goes on, so it is no scalar
  # of one line.
  defp continued(%{keys: [{path, _value, doc} | rest]} = state),
    do: %{state | keys: [{path, nil, doc} | rest]}

  defp continued(state), do: state

  # The value of a scalar on one line, or nil.
  defp scalar(nil), do: nil

  defp scalar(value) do
    case value |> String.trim() |> strip_property() do
      "\"" <> rest -> double_quoted(rest, [])
      "'" <> rest -> single_quoted(rest, [])
      <<c, _::binary>> when c in ~c"[{|>*@`%" -> nil
      plain -> plain(plain)
    end
  end

  # Anchors and tags before a value.
  defp strip_property(<<c, _::binary>> = value) when c in [?&, ?!] do
    case String.split(value, ~r/\s+/, parts: 2) do
      [_, rest] -> strip_property(rest)
      [_] -> ""
    end
  end

  defp strip_property(value), do: value

  defp plain(value) do
    case value |> String.split(~r/(?:\A|\s)#/, parts: 2) |> hd() |> String.trim() do
      v when v in ["", "~", "null", "Null", "NULL"] -> nil
      v -> v
    end
  end

  defp double_quoted(<<"\"", rest::binary>>, acc), do: after_quote(rest, acc)
  defp double_quoted(<<"\\", c, rest::binary>>, acc), do: double_quoted(rest, [escape(c) | acc])
  defp double_quoted(<<c::utf8, rest::binary>>, acc), do: double_quoted(rest, [<<c::utf8>> | acc])
  defp double_quoted(_rest, _acc), do: nil

  defp single_quoted(<<"''", rest::binary>>, acc), do: single_quoted(rest, ["'" | acc])
  defp single_quoted(<<"'", rest::binary>>, acc), do: after_quote(rest, acc)
  defp single_quoted(<<c::utf8, rest::binary>>, acc), do: single_quoted(rest, [<<c::utf8>> | acc])
  defp single_quoted(_rest, _acc), do: nil

  # Only blanks or a comment may follow a closing quote.
  defp after_quote(rest, acc) do
    if Regex.match?(~r/\A\s*(?:#.*)?\z/s, rest),
      do: acc |> Enum.reverse() |> IO.iodata_to_binary(),
      else: nil
  end

  defp escape(?n), do: "\n"
  defp escape(?t), do: "\t"
  defp escape(?r), do: "\r"
  defp escape(?0), do: <<0>>
  defp escape(c), do: <<c>>
  defp problem(state, n, reason), do: %{state | problems: [{n, reason} | state.problems]}

  # A value that opens a nested block: nothing, a comment, or only an
  # anchor or tag.
  defp open?(value) do
    value
    |> String.split(~r/\s+/, trim: true)
    |> Enum.take_while(&(not String.starts_with?(&1, "#")))
    |> Enum.all?(&(String.starts_with?(&1, "&") or String.starts_with?(&1, "!")))
  end

  # `key: value`, `key:` or a quoted key. The key ends at the first `:`
  # followed by a space or the end of the line.
  defp split_key(<<q, _::binary>> = content) when q in [?", ?'] do
    case Regex.run(~r/\A#{<<q>>}((?:[^#{<<q>>}\\]|\\.)*)#{<<q>>}\s*:(?:\s+(.*))?\z/s, content) do
      [_, key] -> key_value(unescape(key), "")
      [_, key, value] -> key_value(unescape(key), value)
      nil -> :error
    end
  end

  defp split_key(<<c, _::binary>>) when c in ~c"[]{}&*!|>%@`,", do: :error

  defp split_key(content) do
    case Regex.run(~r/\A(.*?)\s*:(?:\s+(.*))?\z/s, content) do
      [_, key] -> key_value(key, "")
      [_, key, value] -> key_value(key, value)
      nil -> :error
    end
  end

  defp key_value("", _value), do: :error
  defp key_value(key, value), do: {:ok, key, value}

  defp unescape(key), do: String.replace(key, ~r/\\(.)/s, "\\1")
end

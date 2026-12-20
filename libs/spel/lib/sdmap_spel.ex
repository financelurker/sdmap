# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapSpel do
  @moduledoc ~S"""
  A parser for the Spring Expression Language (SpEL), with source
  positions and limits.

  `parse/2` reads one expression, such as `owner.pets.?[age > 2]`, into a
  tree of `SdmapSpel.Node`s. `parse_template/2` reads text with embedded
  expressions (`#{…}`) and Spring property placeholders (`${…}`), as in
  `@Value("#{${app.timeout:30} * 1000}")`, into an `SdmapSpel.Template`.
  `SdmapSpel.Tree` walks the tree and finds what an expression refers to.

  It only parses: an expression is never evaluated, no class is loaded and
  no bean is looked up. The input is untrusted; limits on its size, its
  nesting and the number of its tokens keep hostile input in check, and
  the functions never raise on their input. They are pure: the same input
  and options give the same result.

  Offsets count bytes of the input from 0; lines and columns count from 1,
  columns in code points (see `position/2`).
  """

  alias SdmapSpel.{Diagnostic, Lexer, Node, Parser, Template}

  @typedoc ~S"""
  Options:

    * `:max_bytes`: larger input is refused (64 KiB)
    * `:max_depth`: deeper nesting of expressions is refused (128)
    * `:max_tokens`: an expression with more tokens is refused (10,000)
    * `:placeholders`: whether `${…}` is a Spring property placeholder
      (`true`)
    * `:prefix` and `:suffix` (templates only): the delimiters of an
      expression (`"#{"` and `"}"`)
  """
  @type option ::
          {:max_bytes, non_neg_integer()}
          | {:max_depth, pos_integer()}
          | {:max_tokens, non_neg_integer()}
          | {:placeholders, boolean()}
          | {:prefix, String.t()}
          | {:suffix, String.t()}

  @defaults [
    max_bytes: 64 * 1024,
    max_depth: 128,
    max_tokens: 10_000,
    placeholders: true,
    prefix: "\#{",
    suffix: "}"
  ]

  @doc "The default options."
  @spec defaults() :: [option()]
  def defaults, do: @defaults

  @doc ~S"""
  Parses one expression.

      iex> {:ok, node} = SdmapSpel.parse("owner?.lastName")
      iex> {node.kind, Enum.map(node.children, & &1.value)}
      {:compound, ["owner", "lastName"]}

      iex> {:error, d} = SdmapSpel.parse("a +")
      iex> {d.code, d.offset}
      {:unexpected_end, 3}
  """
  @spec parse(binary(), [option()]) :: {:ok, Node.t()} | {:error, Diagnostic.t()}
  def parse(text, opts \\ []) when is_binary(text) and is_list(opts) do
    opts = Keyword.merge(@defaults, opts)

    with :ok <- size(text, opts),
         {:ok, node} <- expression(text, 0, byte_size(text), opts) do
      {:ok, node}
    else
      {:error, {code, at, detail}} -> {:error, diagnostic(text, code, at, detail)}
    end
  end

  @doc ~S"""
  Parses a template: text with expressions between `:prefix` and
  `:suffix`, and, with `:placeholders`, Spring property placeholders.

  Returns `{:error, diagnostic}` only for input over `:max_bytes`; any
  other input gives a template, with diagnostics for what is broken.

      iex> {:ok, t} = SdmapSpel.parse_template("Hi \#{user.name}, ${greeting:hello}")
      iex> Enum.map(t.parts, & &1.kind)
      [:text, :expression, :text, :placeholder]
  """
  @spec parse_template(binary(), [option()]) :: {:ok, Template.t()} | {:error, Diagnostic.t()}
  def parse_template(text, opts \\ []) when is_binary(text) and is_list(opts) do
    opts = Keyword.merge(@defaults, opts)

    case size(text, opts) do
      :ok ->
        {parts, problems} = template(text, 0, byte_size(text), opts, [], [], [])

        diagnostics =
          problems
          |> Enum.map(fn {code, at, detail} -> diagnostic(text, code, at, detail) end)
          |> Enum.sort_by(&{&1.offset, &1.code})

        {:ok, %Template{parts: parts, diagnostics: diagnostics}}

      {:error, {code, at, detail}} ->
        {:error, diagnostic(text, code, at, detail)}
    end
  end

  @doc ~S"""
  The line and column (from 1, the column in code points) of a byte
  offset in `text`. A line break is `\n`, `\r\n` or `\r`. Bytes that
  are not valid UTF-8 count as one column each.

      iex> SdmapSpel.position("a\nbé + c", 6)
      {2, 4}
  """
  @spec position(binary(), non_neg_integer()) :: {pos_integer(), pos_integer()}
  def position(text, offset) do
    text |> binary_part(0, min(offset, byte_size(text))) |> count(1, 1)
  end

  defp count(<<"\r\n", rest::binary>>, line, _col), do: count(rest, line + 1, 1)
  defp count(<<c, rest::binary>>, line, _col) when c in [?\n, ?\r], do: count(rest, line + 1, 1)
  defp count(<<_::utf8, rest::binary>>, line, col), do: count(rest, line, col + 1)
  defp count(<<_, rest::binary>>, line, col), do: count(rest, line, col + 1)
  defp count(<<>>, line, col), do: {line, col}

  ## Expressions

  defp size(text, opts) do
    if byte_size(text) > opts[:max_bytes],
      do: {:error, {:limit_exceeded, 0, "max_bytes"}},
      else: :ok
  end

  # Parses the bytes from `from` to `to` of `text` as one expression.
  defp expression(text, from, to, opts) do
    slice = binary_part(text, from, to - from)
    tokens = Lexer.tokens(slice, from, opts[:placeholders])

    if length(tokens) > opts[:max_tokens] do
      {:error, {:limit_exceeded, from, "max_tokens"}}
    else
      {:ok, Parser.parse(tokens, to, opts[:max_depth])}
    end
  catch
    {:spel, code, at, detail} -> {:error, {code, at, detail}}
  end

  ## Templates

  defp template(text, at, stop, _opts, text_acc, parts, problems) when at >= stop do
    {Enum.reverse(flush(text, at, text_acc, parts)), Enum.reverse(problems)}
  end

  defp template(text, at, stop, opts, text_acc, parts, problems) do
    rest = binary_part(text, at, stop - at)
    prefix = opts[:prefix]

    cond do
      prefix != "" and String.starts_with?(rest, prefix) ->
        parts = flush(text, at, text_acc, parts)
        {part, next, problem} = embedded(text, at, stop, opts)
        template(text, next, stop, opts, [], [part | parts], add(problems, problem))

      opts[:placeholders] and String.starts_with?(rest, "${") ->
        parts = flush(text, at, text_acc, parts)
        {part, next, problem} = placeholder(text, at, stop, opts)
        template(text, next, stop, opts, [], [part | parts], add(problems, problem))

      true ->
        start = if text_acc == [], do: at, else: hd(text_acc)
        template(text, at + 1, stop, opts, [start], parts, problems)
    end
  end

  defp add(problems, nil), do: problems
  defp add(problems, problem), do: [problem | problems]

  # The text since the start in `acc` (a list holding the start offset).
  defp flush(_text, _at, [], parts), do: parts

  defp flush(text, at, [start], parts),
    do: [
      %{
        kind: :text,
        text: binary_part(text, start, at - start),
        offset: start,
        length: at - start
      }
      | parts
    ]

  # `#{…}` at `at`: the part, where the template goes on, and a problem.
  defp embedded(text, at, stop, opts) do
    open = byte_size(opts[:prefix])
    suffix = opts[:suffix]

    case closing(text, at + open, stop, suffix) do
      {:ok, close} ->
        len = close + byte_size(suffix) - at

        case expression(text, at + open, close, opts) do
          {:ok, node} ->
            {%{kind: :expression, node: node, offset: at, length: len}, at + len, nil}

          {:error, problem} ->
            {%{kind: :invalid, offset: at, length: len}, at + len, problem}
        end

      :error ->
        {%{kind: :invalid, offset: at, length: stop - at}, stop, {:unclosed_expression, at, nil}}
    end
  end

  # Where the suffix closes an expression that starts at `at`: outside
  # quoted strings and not inside braces the expression opens itself.
  defp closing(text, at, stop, suffix), do: closing(text, at, stop, suffix, 0, nil)

  defp closing(_text, at, stop, _suffix, _depth, _quote) when at >= stop, do: :error

  defp closing(text, at, stop, suffix, depth, nil) do
    c = :binary.at(text, at)

    cond do
      depth == 0 and suffix != "" and at + byte_size(suffix) <= stop and
          binary_part(text, at, byte_size(suffix)) == suffix ->
        {:ok, at}

      c in [?', ?"] ->
        closing(text, at + 1, stop, suffix, depth, c)

      c == ?{ ->
        closing(text, at + 1, stop, suffix, depth + 1, nil)

      c == ?} ->
        closing(text, at + 1, stop, suffix, max(depth - 1, 0), nil)

      true ->
        closing(text, at + 1, stop, suffix, depth, nil)
    end
  end

  defp closing(text, at, stop, suffix, depth, quote) do
    if :binary.at(text, at) == quote,
      do: closing(text, at + 1, stop, suffix, depth, nil),
      else: closing(text, at + 1, stop, suffix, depth, quote)
  end

  defp placeholder(text, at, stop, opts) do
    {key, default, len} = Lexer.placeholder(binary_part(text, at, stop - at), at)

    default_parts =
      if default do
        from = at + 2 + byte_size(key) + 1

        {parts, _} =
          template(text, from, from + byte_size(default), placeholders_only(opts), [], [], [])

        parts
      end

    {%{kind: :placeholder, key: key, default: default_parts, offset: at, length: len}, at + len,
     nil}
  catch
    {:spel, code, at, detail} ->
      {%{kind: :invalid, offset: at, length: stop - at}, stop, {code, at, detail}}
  end

  defp placeholders_only(opts), do: Keyword.put(opts, :prefix, "")

  defp diagnostic(text, code, at, detail) do
    {line, column} = position(text, at)
    %Diagnostic{code: code, offset: at, line: line, column: column, detail: detail}
  end
end

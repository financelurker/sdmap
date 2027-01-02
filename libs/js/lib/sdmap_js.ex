# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJs do
  @moduledoc """
  A parser for JavaScript and TypeScript, with source positions and limits.

  `parse_program/2` reads a whole file: every construct of ECMAScript and
  TypeScript, decorators and JSX included. `parse_statements/2` and
  `parse_expression/2` read a piece of a script, such as the code of an
  HTML event handler, `onclick="return confirmDelete(this.dataset.id)"`.
  `SdmapJs.Node` describes the tree; `SdmapJs.Tree` walks it and names what
  a call calls.

  It reads what is valid and is no check of it: what the grammar allows but
  a later rule of the language forbids, such as two variables of one name,
  is read as it stands.

  It only parses: the code is never run. The input is untrusted; limits on
  its size, its nesting and the number of its tokens keep hostile input in
  check, and the functions never raise on their input. They are pure: the
  same input and options give the same result.

  Offsets count bytes of the input from 0; lines and columns count from 1,
  columns in code points (see `position/2`).
  """

  alias SdmapJs.{Cursor, Declared, Diagnostic, Lexer, Node}
  alias SdmapJs.Parser.{Expressions, Statements}

  @typedoc """
  Options:

    * `:max_bytes`: larger input is refused (64 KiB)
    * `:max_depth`: deeper nesting of expressions is refused (128)
    * `:max_tokens`: input with more tokens is refused (10,000)
  """
  @type option ::
          {:max_bytes, non_neg_integer()}
          | {:max_depth, pos_integer()}
          | {:max_tokens, non_neg_integer()}

  @typedoc "What a file is, see `parse_program/2`."
  @type program_option ::
          {:language, :javascript | :typescript} | {:jsx, boolean()} | {:module, boolean() | nil}

  @defaults [max_bytes: 64 * 1024, max_depth: 128, max_tokens: 10_000]
  @program [max_bytes: 16 * 1024 * 1024, max_depth: 1000, max_tokens: 5_000_000]

  @doc """
  Parses one expression.

      iex> {:ok, node} = SdmapJs.parse_expression("confirmDelete(owner.id)")
      iex> {node.kind, SdmapJs.Tree.callee(node)}
      {:call, "confirmDelete"}

      iex> {:error, d} = SdmapJs.parse_expression("a +")
      iex> {d.code, d.offset}
      {:unexpected_end, 3}
  """
  @spec parse_expression(binary(), [option()]) :: {:ok, Node.t()} | {:error, Diagnostic.t()}
  def parse_expression(text, opts \\ []) when is_binary(text) and is_list(opts),
    do: run(text, Keyword.merge(@defaults, opts), true, &Expressions.sequence/2)

  @doc """
  Parses a list of statements, such as the code of an event handler. An
  empty list is a `:statements` node without children.

      iex> {:ok, node} = SdmapJs.parse_statements("event.preventDefault(); return save()")
      iex> Enum.map(node.children, & &1.kind)
      [:expression_statement, :return]

      iex> {:error, d} = SdmapJs.parse_statements("if (a b()")
      iex> {d.code, d.offset}
      {:unexpected_token, 6}
  """
  @spec parse_statements(binary(), [option()]) :: {:ok, Node.t()} | {:error, Diagnostic.t()}
  def parse_statements(text, opts \\ []) when is_binary(text) and is_list(opts),
    do: run(text, Keyword.merge(@defaults, opts), true, &statements/2)

  @doc """
  Parses a whole file of JavaScript or TypeScript, as a `:statements` node.

  Besides the limits, which are wider here (16 MiB, 5 million tokens, a
  nesting of 1000), the options say what the file is:

    * `:language`: `:javascript` (the default) or `:typescript`
    * `:jsx`: whether elements of JSX may stand in it (`false`); in TypeScript,
      `<T>value` is then no type assertion
    * `:module`: whether it is a module (`true`) or a script (`false`), which
      only matters for `await` outside of functions and for the comments `<!--`
      and `-->`. Without it, the file is read as a module, or else as a script.

      iex> {:ok, node} = SdmapJs.parse_program("export class Owner { name: string }", language: :typescript)
      iex> [class] = node.children
      iex> {class.kind, class.value, class.modifiers}
      {:class, "Owner", ["export"]}
  """
  @spec parse_program(binary(), [option() | program_option()]) ::
          {:ok, Node.t()} | {:error, Diagnostic.t()}
  def parse_program(text, opts \\ []) when is_binary(text) and is_list(opts) do
    opts = @program |> Keyword.merge(opts) |> Keyword.put(:from, Lexer.start(text))

    case opts[:module] do
      nil ->
        with {:error, %{code: code} = error} when code != :limit_exceeded <-
               run(text, opts, false, &statements/2),
             {:error, _} <- run(text, opts, true, &statements/2),
             do: {:error, error}

      module? ->
        run(text, opts, not module?, &statements/2)
    end
  end

  @doc ~S"""
  The names of the functions that a script declares at its top level, in
  order: `function name(…)`, `async function name(…)`, and `var`, `let`
  or `const name =` a function or an arrow function. It only splits the
  script into tokens, so it also reads scripts in page templates, which
  may hold the syntax of a template language; functions declared inside
  blocks or other functions do not count.

      iex> SdmapJs.declared_functions("function a() { function b() {} }\nconst c = (x) => x; let d = 1")
      {:ok, ["a", "c"]}
  """
  @spec declared_functions(binary(), [option()]) ::
          {:ok, [String.t()]} | {:error, Diagnostic.t()}
  def declared_functions(text, opts \\ []) when is_binary(text) and is_list(opts),
    do: read(text, Keyword.merge(@defaults, opts), true, &{:ok, Declared.names(&1)})

  # Parses with the context of a script or a module.
  defp run(text, opts, script?, parse) do
    context = %{
      ts: opts[:language] == :typescript,
      jsx: Keyword.get(opts, :jsx, false),
      await: not script?,
      yield: false,
      in: true,
      then: false,
      decorator: false,
      extends: true,
      depth: 0,
      max_depth: opts[:max_depth]
    }

    read(text, opts, script?, fn cursor ->
      Cursor.attempts(fn -> cursor |> parse.(context) |> finished() end)
    end)
  end

  defp finished({node, %{type: :eof}}), do: {:ok, node}
  defp finished({_node, rest}), do: Cursor.unexpected(rest)

  defp read(text, opts, script?, fun) do
    if byte_size(text) > opts[:max_bytes],
      do: {:error, diagnostic(text, :limit_exceeded, 0, "max_bytes")},
      else: text |> Cursor.new(opts[:from] || 0, opts[:max_tokens], script?) |> fun.()
  catch
    {:js, code, at, detail} -> {:error, diagnostic(text, code, at, detail)}
  end

  defp statements(cursor, context) do
    {list, rest} = Statements.program(cursor, context)
    at = if list == [], do: rest.last, else: hd(list).offset
    {%Node{kind: :statements, offset: at, length: rest.last - at, children: list}, rest}
  end

  @doc ~S"""
  The line and column (from 1, the column in code points) of a byte
  offset in `text`. A line break is `\n`, `\r\n`, `\r`, U+2028 or U+2029.
  Bytes that are not valid UTF-8 count as one column each.

      iex> SdmapJs.position("a\nbé + c", 6)
      {2, 4}
  """
  @spec position(binary(), non_neg_integer()) :: {pos_integer(), pos_integer()}
  def position(text, offset) do
    text |> binary_part(0, min(offset, byte_size(text))) |> count(1, 1)
  end

  defp count(<<"\r\n", rest::binary>>, line, _col), do: count(rest, line + 1, 1)
  defp count(<<c, rest::binary>>, line, _col) when c in [?\n, ?\r], do: count(rest, line + 1, 1)

  defp count(<<c::utf8, rest::binary>>, line, _col) when c in [0x2028, 0x2029],
    do: count(rest, line + 1, 1)

  defp count(<<_::utf8, rest::binary>>, line, col), do: count(rest, line, col + 1)
  defp count(<<_, rest::binary>>, line, col), do: count(rest, line, col + 1)
  defp count(<<>>, line, col), do: {line, col}

  defp diagnostic(text, code, at, detail) do
    {line, column} = position(text, at)
    %Diagnostic{code: code, offset: at, line: line, column: column, detail: detail}
  end
end

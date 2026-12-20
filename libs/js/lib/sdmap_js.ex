# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJs do
  @moduledoc """
  A parser for JavaScript expressions and simple statement lists, with
  source positions and limits: enough to read the code of an HTML event
  handler, such as `onclick="return confirmDelete(this.dataset.id)"`.
  It is not a parser of whole ECMAScript programs.

  `parse_expression/2` reads one expression, `parse_statements/2` a list
  of statements as in a handler: expression statements, `return`, `var`,
  `let` and `const` with plain names, and empty statements, separated by
  `;` or line breaks. Control flow (`if`, loops, `try`, blocks),
  `function` and `class`, arrow functions with a block body, methods in
  object literals, destructuring and tagged templates are reported as
  `:unsupported_syntax`, with the keyword or construct as detail.
  `SdmapJs.Tree` walks a tree and names what a call calls.

  It only parses: the code is never run. The input is untrusted; limits on
  its size, its nesting and the number of its tokens keep hostile input in
  check, and the functions never raise on their input. They are pure: the
  same input and options give the same result.

  Offsets count bytes of the input from 0; lines and columns count from 1,
  columns in code points (see `position/2`).
  """

  alias SdmapJs.{Diagnostic, Lexer, Node, Parser}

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

  @defaults [max_bytes: 64 * 1024, max_depth: 128, max_tokens: 10_000]

  @doc "The default options."
  @spec defaults() :: [option()]
  def defaults, do: @defaults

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
    do: run(text, opts, &Parser.expression/2)

  @doc """
  Parses a list of statements, such as the code of an event handler. An
  empty list is a `:statements` node without children.

      iex> {:ok, node} = SdmapJs.parse_statements("event.preventDefault(); return save()")
      iex> Enum.map(node.children, & &1.kind)
      [:expression_statement, :return]

      iex> {:error, d} = SdmapJs.parse_statements("if (a) b()")
      iex> {d.code, d.detail}
      {:unsupported_syntax, "if"}
  """
  @spec parse_statements(binary(), [option()]) :: {:ok, Node.t()} | {:error, Diagnostic.t()}
  def parse_statements(text, opts \\ []) when is_binary(text) and is_list(opts),
    do: run(text, opts, &Parser.statements/2)

  @doc ~S"""
  The names of the functions that a script declares at its top level, in
  order: `function name(…)`, `async function name(…)`, and `var`, `let`
  or `const name =` a function or an arrow function. It only splits the
  script into tokens, so it reads whole programs; functions declared
  inside blocks or other functions do not count.

      iex> SdmapJs.declared_functions("function a() { function b() {} }\nconst c = (x) => x; let d = 1")
      {:ok, ["a", "c"]}
  """
  @spec declared_functions(binary(), [option()]) ::
          {:ok, [String.t()]} | {:error, Diagnostic.t()}
  def declared_functions(text, opts \\ []) when is_binary(text) and is_list(opts),
    do: run(text, opts, fn tokens, _depth -> declared(tokens, 0, true, []) end)

  # Walks the tokens with the depth of brackets and whether a statement
  # starts here (at the start, after `;`, after a block, on a new line).
  defp declared([{:eof, _, _, _, _} | _], _depth, _start, acc),
    do: acc |> Enum.reverse() |> Enum.uniq()

  defp declared([{_, _, _, _, true} | _] = tokens, 0, false, acc),
    do: declared(tokens, 0, true, acc)

  defp declared([{:identifier, "async", _, _, _} | rest], 0, true, acc),
    do: declared(rest, 0, true, acc)

  defp declared(
         [{:keyword, "function", _, _, _}, {:identifier, name, _, _, _} | rest],
         0,
         true,
         acc
       ),
       do: declared(rest, 0, false, [name | acc])

  defp declared(
         [{kind, k, _, _, _}, {:identifier, name, _, _, _}, {:punct, "=", _, _, _} | rest],
         0,
         true,
         acc
       )
       when (kind == :keyword and k in ["var", "const"]) or (kind == :identifier and k == "let") do
    declared(rest, 0, false, if(function_value?(rest), do: [name | acc], else: acc))
  end

  defp declared([{:punct, p, _, _, _} | rest], depth, _start, acc) when p in ["{", "(", "["],
    do: declared(rest, depth + 1, false, acc)

  defp declared([{:punct, p, _, _, _} | rest], depth, _start, acc) when p in ["}", ")", "]"] do
    depth = max(depth - 1, 0)
    declared(rest, depth, depth == 0 and p == "}", acc)
  end

  defp declared([{:punct, ";", _, _, _} | rest], depth, _start, acc),
    do: declared(rest, depth, depth == 0, acc)

  defp declared([_ | rest], depth, _start, acc), do: declared(rest, depth, false, acc)

  defp function_value?([{:keyword, "function", _, _, _} | _]), do: true
  defp function_value?([{:identifier, "async", _, _, _} | _]), do: true
  defp function_value?([{:identifier, _, _, _, _}, {:punct, "=>", _, _, _} | _]), do: true
  defp function_value?([{:punct, "(", _, _, _} | rest]), do: arrow?(rest, 1)
  defp function_value?(_tokens), do: false

  # Whether the parentheses that open before `tokens` close before `=>`.
  defp arrow?([{:punct, "(", _, _, _} | rest], depth), do: arrow?(rest, depth + 1)
  defp arrow?([{:punct, ")", _, _, _} | rest], 1), do: match?([{:punct, "=>", _, _, _} | _], rest)
  defp arrow?([{:punct, ")", _, _, _} | rest], depth), do: arrow?(rest, depth - 1)
  defp arrow?([{:eof, _, _, _, _} | _], _depth), do: false
  defp arrow?([_ | rest], depth), do: arrow?(rest, depth)

  defp run(text, opts, parse) do
    opts = Keyword.merge(@defaults, opts)

    if byte_size(text) > opts[:max_bytes] do
      {:error, diagnostic(text, :limit_exceeded, 0, "max_bytes")}
    else
      tokens = Lexer.tokens(text, opts[:max_tokens])
      {:ok, parse.(tokens, opts[:max_depth])}
    end
  catch
    {:js, code, at, detail} -> {:error, diagnostic(text, code, at, detail)}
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

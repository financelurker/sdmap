# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapHtml do
  @moduledoc """
  A tolerant HTML parser with source positions and limits.

  `parse/2` reads the bytes of an HTML document or template and returns a
  simplified tree (`SdmapHtml.Document`) with line, column and byte offset
  for every node and attribute, and diagnostics for whatever is broken.
  Any input yields a tree: the parser never raises on its input and only
  refuses input over the size limit. It is a pure function: the same
  bytes and options give the same tree, on any machine.

  The input is untrusted. It is only parsed, never executed; limits on
  size, depth, attributes, nodes, character references and diagnostics
  keep a hostile document from exhausting memory or time.

  ## The tree

  `SdmapHtml.Document` holds the top-level nodes. A node is one of
  `SdmapHtml.Element`, `SdmapHtml.Text`, `SdmapHtml.Comment` and
  `SdmapHtml.Doctype`. Every node has an `id`: its index in document order
  (preorder) from 0, which is how other code refers to a node (it is the
  node reference of the tree that the `html` analyzer hands to dialects).
  `SdmapHtml.Tree` finds nodes, their parents and attributes.

  Lines and columns count from 1; columns count Unicode code points. A
  `\\r\\n` or `\\r` counts as one line break. Offsets count bytes of the
  original file from 0, whatever its encoding, including a byte order
  mark.

  ## Differences from browsers

  Tokenizing follows the WHATWG HTML standard. Building the tree follows
  it where it decides which element a node belongs to: void elements, raw
  text elements (`script`, `style`, `textarea`, `title` and others),
  implied end tags (such as `<p>` before a `<div>`, `<li>` before the next
  `<li>`, table cells and rows, `<option>`), scopes of end tags, and SVG
  and MathML content. On purpose, the tree stays close to the source:

    * no element is added that is not in the source, such as an implied
      `html`, `head`, `body` or `tbody`, so that template fragments keep
      their shape;
    * no node is moved: no adoption agency for misnested formatting
      elements (`<b><i></b></i>` closes `i` at `</b>`), no foster
      parenting of content misplaced in tables;
    * a `<form>` inside a form, and a second `html`, `head` or `body`
      inside one, are ignored, as browsers do;
    * `noscript` is read as markup (scripting disabled), so that its
      content is found;
    * names of SVG and MathML elements and attributes stay in lower case.

  See `SdmapHtml.Encoding` for how the encoding is determined.
  """

  alias SdmapHtml.{
    Comment,
    Diagnostic,
    Doctype,
    Document,
    Element,
    Encoding,
    Text,
    Tokenizer,
    TreeBuilder
  }

  @typedoc "A node of the tree."
  @type tree_node :: Element.t() | Text.t() | Comment.t() | Doctype.t()

  @typedoc "A node reference: the node's `id`, its index in document order."
  @type node_ref :: non_neg_integer()

  @typedoc """
  Options of `parse/2`:

    * `:encoding`: the encoding known from outside the document, such as
      from a `Content-Type` header or a configuration, as a label; a byte
      order mark still wins
    * `:default_encoding`: used when nothing says an encoding (`"utf-8"`)
    * `:max_bytes`: larger input is refused (8 MiB)
    * `:max_depth`: elements that would be nested deeper are added flat,
      as siblings at the deepest level (512)
    * `:max_attributes`: further attributes of an element are dropped (256)
    * `:max_nodes`: the rest of the document is left out (500,000)
    * `:max_character_references`: further references stay as written
      (200,000)
    * `:max_diagnostics`: further ones are counted in one
      `:too_many_diagnostics` (1,000)
    * `:self_closing`: `:void` (as browsers do: `/>` closes only void
      and foreign elements) or `:all` (`/>` closes every element, as the
      parsers of template engines such as Thymeleaf do) (`:void`)
  """
  @type option ::
          {:encoding, String.t() | nil}
          | {:default_encoding, String.t()}
          | {:max_bytes, non_neg_integer()}
          | {:max_depth, pos_integer()}
          | {:max_attributes, non_neg_integer()}
          | {:max_nodes, non_neg_integer()}
          | {:max_character_references, non_neg_integer()}
          | {:max_diagnostics, non_neg_integer()}
          | {:self_closing, :void | :all}

  @defaults [
    encoding: nil,
    default_encoding: "utf-8",
    max_bytes: 8 * 1024 * 1024,
    max_depth: 512,
    max_attributes: 256,
    max_nodes: 500_000,
    max_character_references: 200_000,
    max_diagnostics: 1_000,
    self_closing: :void
  ]

  @doc "The default options of `parse/2`."
  @spec defaults() :: [option()]
  def defaults, do: @defaults

  @doc """
  Parses an HTML document.

  Returns `{:ok, document}` for any input up to `:max_bytes`, with
  diagnostics for what is broken, and `{:error, diagnostic}` with code
  `:input_too_large` for larger input. Raises `ArgumentError` only for
  invalid options, such as an unsupported `:default_encoding`.

      iex> {:ok, doc} = SdmapHtml.parse(~s(<form action="/owners"><input name=lastName></form>))
      iex> [%SdmapHtml.Element{name: "form", children: [input]}] = doc.children
      iex> {input.name, SdmapHtml.Tree.attribute(input, "name")}
      {"input", "lastName"}
  """
  @spec parse(binary(), [option()]) :: {:ok, Document.t()} | {:error, Diagnostic.t()}
  def parse(bytes, opts \\ []) when is_binary(bytes) and is_list(opts) do
    opts = options(opts)

    if byte_size(bytes) > opts[:max_bytes] do
      {:error, %Diagnostic{code: :input_too_large, line: 1, column: 1}}
    else
      {:ok, build(bytes, opts)}
    end
  end

  defp options(opts) do
    opts = Keyword.merge(@defaults, opts)

    if opts[:self_closing] not in [:void, :all],
      do: raise(ArgumentError, "self_closing must be :void or :all")

    case Encoding.label(opts[:default_encoding]) do
      {:ok, name} ->
        Keyword.put(opts, :default_encoding, name)

      :error ->
        raise ArgumentError, "unsupported default encoding #{inspect(opts[:default_encoding])}"
    end
  end

  defp build(bytes, opts) do
    {encoding, source, bom, unsupported} =
      Encoding.sniff(bytes, opts[:encoding], opts[:default_encoding])

    body = binary_part(bytes, bom, byte_size(bytes) - bom)
    tokenizer = Tokenizer.new(body, encoding, bom, opts)

    tokenizer =
      if unsupported,
        do: Tokenizer.report(tokenizer, :unsupported_encoding, {1, 1, 0}, unsupported),
        else: tokenizer

    tokenizer = invalid_bytes(tokenizer, body, encoding, bom)

    {children, count, tokenizer} = TreeBuilder.build(tokenizer, opts)

    %Document{
      children: children,
      encoding: encoding,
      encoding_source: source,
      diagnostics: Enum.sort_by(tokenizer.diagnostics, &{&1.line, &1.column, &1.code, &1.detail}),
      node_count: count
    }
  end

  # One diagnostic, at the first byte sequence that is not valid in the
  # encoding.
  defp invalid_bytes(tokenizer, body, "utf-8", offset) do
    if String.valid?(body),
      do: tokenizer,
      else: first_invalid(tokenizer, body, "utf-8", offset, 1, 1)
  end

  defp invalid_bytes(tokenizer, body, "utf-16" <> _ = encoding, offset),
    do: first_invalid(tokenizer, body, encoding, offset, 1, 1)

  defp invalid_bytes(tokenizer, _, _, _), do: tokenizer

  defp first_invalid(tokenizer, bytes, encoding, offset, line, col) do
    case Encoding.next(encoding, bytes) do
      :eof ->
        tokenizer

      {:invalid, _, _} ->
        Tokenizer.report(tokenizer, :invalid_byte_sequence, {line, col, offset}, encoding)

      {c, w, rest} ->
        {line, col} = advance(c, rest, encoding, line, col)
        first_invalid(tokenizer, rest, encoding, offset + w, line, col)
    end
  end

  # A `\r` followed by `\n` is one line break: the `\r` does not move.
  defp advance(?\r, rest, encoding, line, col) do
    case Encoding.next(encoding, rest) do
      {?\n, _, _} -> {line, col}
      _ -> {line + 1, 1}
    end
  end

  defp advance(?\n, _, _, line, _), do: {line + 1, 1}
  defp advance(_, _, _, line, col), do: {line, col + 1}
end

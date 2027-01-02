# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJs.Parser.Jsx do
  @moduledoc false
  # Elements of JSX, such as `<Page title="Owners">{rows}</Page>`.

  import SdmapJs.Cursor

  alias SdmapJs.Lexer
  alias SdmapJs.Parser.{Expressions, Types}

  @doc false
  # An element from its `<` on.
  def element(%{at: at} = p, c) do
    {element, p} = open(p, at, c)
    {element, next(p)}
  end

  # The element with the cursor on its last `>`, since what follows may be text.
  defp open(p, at, c) do
    p = next(p)

    if at?(p, ">") do
      {children, p} = children(p, c, [])
      {ending(p, :jsx_element, at, children: children), p}
    else
      {name, p} = name(p)
      {types, p} = if c.ts, do: Types.arguments(p, c), else: {[], p}
      {attributes, p} = attributes(p, c, [])

      {children, p} =
        if at?(p, "/"), do: {[], closing(next(p))}, else: children(closing(p), c, [])

      fields = [value: name, types: types, children: attributes ++ children]
      {ending(p, :jsx_element, at, fields), p}
    end
  end

  defp closing(p) when at?(p, ">"), do: p
  defp closing(p), do: unexpected(p)

  defp ending(p, kind, at, fields), do: %{node(p, kind, at, fields) | length: p.stop - at}

  # A name of a tag or an attribute: `div`, `my-tag`, `a:b` or `ui.Page`.
  defp name(p) do
    {name, p} = word(p)

    cond do
      at?(p, ":") ->
        {local, p} = word(next(p))
        {name <> ":" <> local, p}

      at?(p, ".") ->
        {local, p} = name(next(p))
        {name <> "." <> local, p}

      true ->
        {name, p}
    end
  end

  defp word(%{type: type} = p) when type in [:name, :keyword] do
    {name, stop} = Lexer.jsx_name(p.source, p.at)
    {name, p |> reread(:name, name, stop) |> next()}
  end

  defp word(p), do: unexpected(p)

  defp attributes(p, _c, acc) when at?(p, ">") or at?(p, "/"), do: {Enum.reverse(acc), p}

  defp attributes(%{at: at} = p, c, acc) when at?(p, "{") do
    {value, p} = Expressions.assignment(expect(next(p), "..."), inside(c, p))
    p = expect(p, "}")
    attributes(p, c, [node(p, :spread, at, children: [value]) | acc])
  end

  defp attributes(%{at: at} = p, c, acc) do
    {name, p} = name(p)
    {value, p} = if at?(p, "="), do: value(p, c), else: {[], p}
    attributes(p, c, [node(p, :jsx_attribute, at, value: name, children: value) | acc])
  end

  # The value of an attribute, from its `=` on.
  defp value(equals, c) do
    # A string here has no escapes, so its end is not the one that JavaScript sees.
    at = quote_at(equals)

    if at do
      {text, stop} = Lexer.jsx_string(equals.source, at)
      p = %{equals | type: :string, value: text, at: at, stop: stop} |> next()
      {[node(p, :string, at, value: text)], p}
    else
      p = next(equals)
      if at?(p, "{"), do: braces(p, c), else: nested(p, c)
    end
  end

  defp quote_at(p) do
    rest = binary_part(p.source, p.stop, byte_size(p.source) - p.stop)
    at = p.stop + byte_size(rest) - byte_size(String.trim_leading(rest))
    if at < byte_size(p.source) and :binary.at(p.source, at) in [?", ?'], do: at
  end

  defp braces(%{at: at} = p, c) do
    {values, p} = expression(next(p), inside(c, p))
    {[ending(p, :jsx_expression, at, children: values)], next(p)}
  end

  defp nested(p, c) when at?(p, "<") do
    {element, p} = element(p, inside(c, p))
    {[element], p}
  end

  defp nested(p, _c), do: unexpected(p)

  # What is in braces, with the cursor on the closing one.
  defp expression(p, _c) when at?(p, "}"), do: {[], p}

  defp expression(%{at: at} = p, c) do
    if at?(p, "...") do
      {value, p} = Expressions.assignment(next(p), c)
      if not at?(p, "}"), do: unexpected(p)
      {[node(p, :spread, at, children: [value])], p}
    else
      {value, p} = Expressions.sequence(p, c)
      if not at?(p, "}"), do: unexpected(p)
      {[value], p}
    end
  end

  # Text, elements and expressions up to the closing tag; the cursor is on the `>` or `}`
  # before them, and then on the last `>` of the closing tag.
  defp children(%{stop: from} = p, c, acc) do
    {text, stop} = Lexer.jsx_text(p.source, from)
    p = p |> reread(p.type, p.value, stop) |> next()
    acc = if text == "", do: acc, else: [text_node(text, from) | acc]

    cond do
      at?(p, "{") ->
        {values, last} = expression(next(p), inside(c, p))
        children(last, c, [ending(last, :jsx_expression, p.at, children: values) | acc])

      at?(p, "<") and at?(next(p), "/") ->
        p = next(next(p))
        p = if at?(p, ">"), do: p, else: p |> name() |> elem(1) |> closing()
        {Enum.reverse(acc), p}

      at?(p, "<") ->
        {element, p} = open(p, p.at, deeper(c, p))
        children(p, c, [element | acc])

      true ->
        unexpected(p)
    end
  end

  defp text_node(text, at),
    do: %SdmapJs.Node{kind: :jsx_text, value: text, offset: at, length: byte_size(text)}
end

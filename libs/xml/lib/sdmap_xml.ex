# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapXml do
  @moduledoc """
  Reads an XML document of an analyzed artifact, such as `web.xml`, a
  Spring bean definition file or JPA's `orm.xml`, into a tree of
  elements, with OTP's `xmerl_sax_parser`.

  The document is untrusted, so before parsing:

    * a document type declaration with an internal subset (`<!DOCTYPE x
      [...]>`) or any entity declaration (`<!ENTITY`) is refused, so that
      no entity can be expanded (no "billion laughs");
    * external entities and DTDs are never loaded (`external_entities:
      none`), so nothing is read from files or the network.

  While parsing, depth and element count are limited. Only elements,
  attributes and text are kept; comments and processing instructions are
  dropped. Names are local names with their namespace URI, values are
  strings.
  """

  @max_depth 64
  @max_elements 100_000

  @typedoc "An element: local name, namespace URI (`\"\"` for none), attributes by local name, text and children in document order."
  @type element :: %{
          name: String.t(),
          ns: String.t(),
          attrs: %{String.t() => String.t()},
          text: String.t(),
          children: [element()]
        }

  @typedoc "Why a document was not read."
  @type problem :: :entity_declaration | :too_deep | :too_many_elements | :malformed

  @doc """
  Parses `bytes` and returns the root element.

      iex> {:ok, root} = SdmapXml.parse(~s(<a x="1"><b>hi</b></a>))
      iex> {root.name, root.attrs, hd(root.children).text}
      {"a", %{"x" => "1"}, "hi"}

      iex> SdmapXml.parse(~s(<!DOCTYPE a [<!ENTITY e "x">]><a>&e;</a>))
      {:error, :entity_declaration}
  """
  @spec parse(binary()) :: {:ok, element()} | {:error, problem()}
  def parse(bytes) when is_binary(bytes) do
    if Regex.match?(~r/<!DOCTYPE[^>\[]*\[|<!ENTITY/, bytes) do
      {:error, :entity_declaration}
    else
      sax(bytes)
    end
  end

  defp sax(bytes) do
    options = [
      event_fun: &event/3,
      event_state: %{stack: [], root: nil, count: 0, problem: nil},
      external_entities: :none
    ]

    case :xmerl_sax_parser.stream(bytes, options) do
      {:ok, %{problem: problem}, _rest} when problem != nil -> {:error, problem}
      {:ok, %{root: root}, _rest} when root != nil -> {:ok, root}
      _ -> {:error, :malformed}
    end
  end

  # Past a limit, the rest of the document is only scanned, not kept.
  defp event(_event, _location, %{problem: problem} = state) when problem != nil, do: state

  defp event({:startElement, _, _, _, _}, _location, %{count: count} = state)
       when count >= @max_elements,
       do: %{state | problem: :too_many_elements}

  defp event({:startElement, _, _, _, _}, _location, %{stack: stack} = state)
       when length(stack) >= @max_depth,
       do: %{state | problem: :too_deep}

  defp event({:startElement, uri, local, _qname, attributes}, _location, state) do
    element = %{
      name: to_string(local),
      ns: to_string(uri),
      attrs:
        Map.new(attributes, fn {_uri, _prefix, name, value} ->
          {to_string(name), to_string(value)}
        end),
      text: [],
      children: []
    }

    %{state | stack: [element | state.stack], count: state.count + 1}
  end

  defp event({:characters, chars}, _location, %{stack: [top | rest]} = state),
    do: %{state | stack: [%{top | text: [top.text, to_string(chars)]} | rest]}

  defp event({:endElement, _uri, _local, _qname}, _location, %{stack: [top | rest]} = state) do
    done = %{
      top
      | text: top.text |> IO.iodata_to_binary() |> String.trim(),
        children: Enum.reverse(top.children)
    }

    case rest do
      [] -> %{state | stack: [], root: done}
      [parent | more] -> %{state | stack: [%{parent | children: [done | parent.children]} | more]}
    end
  end

  defp event(_event, _location, state), do: state

  @doc "The children of `element` with local name `name`."
  @spec children(element(), String.t()) :: [element()]
  def children(element, name), do: Enum.filter(element.children, &(&1.name == name))

  @doc "The text of the first child named `name`, or `nil`."
  @spec child_text(element(), String.t()) :: String.t() | nil
  def child_text(element, name) do
    case children(element, name) do
      [first | _] -> first.text
      [] -> nil
    end
  end
end

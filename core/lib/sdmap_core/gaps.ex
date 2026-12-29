# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapCore.Gaps do
  @moduledoc """
  What the analyzers report about the analyzed application, in the attribute
  `diagnostics` of the element that it is about, so that every output can
  name the gap there.

  A diagnostic is about the element that its location names: by id
  (`element`), or by key (`method`, `class`); else about the artifact of its
  `source`. One that names none of them, and what a run reports about itself
  (an analyzer that fails, an estimate that is not possible), stays with the
  run.

  A text that may hold a secret is left out; the code of the diagnostic and its
  place stay.

  The work grows with the elements and the diagnostics: the elements are
  walked once, and once more for an index if a diagnostic names a key or
  only its source.
  """

  alias SdmapSdk.{Diagnostic, Element, Ui}
  alias SdmapSpec.ConfigValue

  @doc """
  The elements with the diagnostics, each given with the name of the
  analyzer that reports it, or `"core"` for the build itself.
  """
  @spec put([Element.t()], [{Diagnostic.t(), String.t()}]) :: [Element.t()]
  def put(elements, []), do: elements

  def put(elements, found) do
    index = if Enum.all?(found, &named?/1), do: %{}, else: index(elements)

    found = Enum.group_by(found, fn {d, _analyzer} -> element(d.location, index) end)

    for e <- elements, do: with_entries(e, Map.get(found, e.id, []))
  end

  defp named?({%{location: location}, _analyzer}), do: is_map_key(location, "element")

  defp element(%{"element" => id}, _index), do: id

  defp element(%{"source" => source} = location, index) do
    key = location["method"] || location["class"]
    index[{source, key}] || index[{source, :artifact}]
  end

  defp element(_location, _index), do: nil

  defp index(elements) do
    # The first artifact of a source is the one that holds the others.
    for %{type: type} = e <- elements, type in ["function", "unit", "artifact"], reduce: %{} do
      index ->
        index = Map.put_new(index, {e.source, e.key}, e.id)

        if type == "artifact" and e.parent == nil,
          do: Map.put_new(index, {e.source, :artifact}, e.id),
          else: index
    end
  end

  defp with_entries(e, []), do: e

  defp with_entries(%Element{attributes: attributes} = e, found) do
    entries = for {d, analyzer} <- found, do: entry(d, analyzer, e)
    all = Ui.diagnostics(Map.get(attributes, "diagnostics", []) ++ entries)
    %{e | attributes: Map.put(attributes, "diagnostics", all)}
  end

  defp entry(%Diagnostic{location: location} = d, analyzer, element) do
    {line, detail} = detail(d.message, element.key)

    Ui.diagnostic(Atom.to_string(d.code), analyzer,
      path: location["entry"] || location["path"],
      line: line,
      detail: if(secret?(detail), do: nil, else: detail)
    )
  end

  # Whether a text may hold a secret: a value given to a name of one, a string
  # beside such a name, or the user info of a URL.
  defp secret?(detail) do
    strings = for [string] <- Regex.scan(~r/"(?:\\.|[^"\\])*"/u, detail), do: string
    texts = [" " <> detail | strings]

    detail =~ ~r{://[^/\s]*@} or ConfigValue.hide_secrets(texts) != texts or
      ~r/([\w.$-]+)\s*=\s*\S/u
      |> Regex.scan(detail)
      |> Enum.any?(fn [_, name] -> ConfigValue.secret_key?(name) end)
  end

  # A message for a run names the element and the line first. At the element,
  # the one is known and the other has a member of its own.
  defp detail(message, key) do
    with true <- String.starts_with?(message, key),
         rest = binary_part(message, byte_size(key), byte_size(message) - byte_size(key)),
         [_, line, text] <- Regex.run(~r/\A(?: \(line ([1-9]\d*)\))?: (.+)\z/s, rest) do
      {if(line != "", do: String.to_integer(line)), text}
    else
      _ -> {nil, message}
    end
  end
end

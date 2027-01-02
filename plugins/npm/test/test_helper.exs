# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

ExUnit.start()

defmodule SdmapNpm.TestHelper do
  @moduledoc false

  alias SdmapNpm.{Analyzer, Connector}
  alias SdmapSdk.Analyzer.{Input, SnapshotSource}

  @doc "Writes files, as text or as an object for JSON, below `dir`."
  def write(dir, files) do
    for {path, content} <- files do
      file = Path.join(dir, path)
      File.mkdir_p!(Path.dirname(file))
      File.write!(file, if(is_binary(content), do: content, else: JSON.encode!(content)))
    end
  end

  def acquire(dir, options \\ %{}, source \\ []) do
    fields = [id: "app", type: "npm", mode: :refreshed, base_dir: dir]
    options = Map.merge(%{"path" => "."}, options)
    Connector.acquire(struct!(SdmapSdk.Source, fields ++ source ++ [options: options]))
  end

  @doc "What the analyzer says of the project in `dir`."
  def analyze(dir) do
    {:ok, acquisition} = acquire(dir)
    parts = for p <- acquisition.parts, do: {"app/" <> p.name, p.items}
    items = [{"app", acquisition.items} | parts]
    contents = for {id, list} <- items, i <- list, into: %{}, do: {{id, i.key}, i.content}

    read = fn source, key ->
      case contents[{source, key}] do
        {:binary, bytes} -> {:ok, bytes}
        {:file, file} -> File.read(file)
        nil -> {:error, :unknown_item}
      end
    end

    sources =
      for {id, list} <- items,
          do: %SnapshotSource{id: id, type: "npm", mode: :refreshed, items: list}

    {:ok, contribution} =
      Analyzer.analyze(
        struct!(Input, sources: sources, elements: [], links: [], options: %{}, read: read)
      )

    contribution
  end
end

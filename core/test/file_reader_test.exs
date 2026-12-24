# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapCore.FileReaderTest do
  use ExUnit.Case, async: true

  import SdmapCore.TestHelper

  @moduletag :tmp_dir

  defmodule Bundle do
    @moduledoc false
    @behaviour SdmapSdk.Connector

    @impl true
    def type, do: "bundle"
    @impl true
    def sdk_version, do: "0.1.0"
    @impl true
    def validate_options(_), do: :ok

    # One item "bundle" that holds the files of the options, one per line
    # as `path=content`.
    @impl true
    def acquire(source) do
      content =
        Enum.map_join(Enum.sort(source.options["files"]), "\n", fn {k, v} -> "#{k}=#{v}" end)

      {:ok,
       [%SdmapSdk.Item{key: "bundle", content: {:binary, content}, origin: "o", revision: "r"}]}
    end

    @impl true
    def file_reader(read_item) do
      with {:ok, bytes} <- read_item.("bundle") do
        files =
          for line <- String.split(bytes, "\n", trim: true), into: %{} do
            [path, content] = String.split(line, "=", parts: 2)
            {path, content}
          end

        {:ok,
         fn path ->
           case Map.fetch(files, path) do
             {:ok, content} -> {:ok, content}
             :error -> {:error, SdmapSdk.Diagnostic.error(:not_found, "no such file")}
           end
         end}
      end
    end
  end

  defmodule Files do
    @moduledoc false
    @behaviour SdmapSdk.Analyzer
    alias SdmapSdk.{Analyzer.Contribution, Element}

    @impl true
    def type, do: "files"
    @impl true
    def sdk_version, do: "0.1.0"
    @impl true
    def requires, do: []
    @impl true
    def provides, do: ["unit"]
    @impl true
    def reads, do: []
    @impl true
    def validate_options(_), do: :ok

    # Reads the files of the option `paths` of each source and records
    # what it read.
    @impl true
    def analyze(input) do
      elements =
        for s <- input.sources,
            {:ok, read} = SdmapSdk.Analyzer.file_reader(input, s.id),
            path <- input.options["paths"] do
          content =
            case read.(path) do
              {:ok, content} -> content
              {:error, d} -> Atom.to_string(d.code)
            end

          Element.new("unit", s.id, path, layers: [], attributes: %{"content" => content})
        end

      {:ok, %Contribution{elements: elements}}
    end
  end

  test "an analyzer reads files inside an item through the connector, others as items",
       %{tmp_dir: dir} do
    config =
      write_config(dir, %{
        "sources" => [
          %{
            "id" => "zip",
            "type" => "bundle",
            "mode" => "refreshed",
            "options" => %{"files" => %{"web/index.html" => "<p>", "a.txt" => "A"}}
          },
          %{
            "id" => "dir",
            "type" => "fake",
            "mode" => "refreshed",
            "options" => %{"items" => %{"web/index.html" => "<b>"}}
          }
        ],
        "analyzers" => [%{"type" => "files", "options" => %{"paths" => ["web/index.html", "b"]}}]
      })

    plugins = plugins() ++ [Bundle, Files]
    assert {:ok, _} = SdmapCore.acquire(config, plugins, now: now())
    assert {:ok, %{map: map}} = SdmapCore.build(config, plugins)

    assert for(
             %{"type" => "unit"} = e <- map["elements"],
             do: {e["source"], e["key"], e["attributes"]["content"]}
           )
           |> Enum.sort() == [
             {"dir", "b", "unknown_item"},
             {"dir", "web/index.html", "<b>"},
             {"zip", "b", "not_found"},
             {"zip", "web/index.html", "<p>"}
           ]
  end
end

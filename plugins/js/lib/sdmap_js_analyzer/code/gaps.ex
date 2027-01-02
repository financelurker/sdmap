# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJsAnalyzer.Code.Gaps do
  @moduledoc """
  Which constructs the code of an application holds that the map leaves out,
  not yet or for good, by the catalog `priv/catalog/typescript.tsv`.

  It counts what `SdmapJs.Constructs` does. Of a package that is in the
  catalog, a name that is not there is told too.
  """

  alias SdmapJsAnalyzer.Code.Project
  alias SdmapSdk.Catalog

  @typedoc "The entries that can be counted, and the packages that they are from."
  @type t :: %{entries: %{{String.t(), String.t()} => Catalog.entry()}, packages: MapSet.t()}

  @doc "Reads the catalog."
  @spec read() :: t()
  def read do
    path = Application.app_dir(:sdmap_js_analyzer, "priv/catalog/typescript.tsv")

    # Members are not counted, and a name that is always there has one area.
    entries =
      for e <- path |> File.read!() |> Catalog.parse(),
          not (e.name =~ ~r/^[\w$]+[#.]/),
          into: %{},
          do: {{area(e.area), e.name}, e}

    packages =
      for {{area, _}, _} <- entries, area =~ ~r/^(@|rxjs)/, into: MapSet.new(), do: area

    %{entries: entries, packages: packages}
  end

  defp area("lib." <> _), do: "lib"
  defp area(area), do: area

  @doc "The entries of the attribute `diagnostics` of the artifact that holds the `files`."
  @spec diagnostics(
          t(),
          [{String.t(), Project.file()}],
          (String.t() -> {:ok, binary()} | {:error, term()}),
          String.t()
        ) :: [map()]
  def diagnostics(catalog, files, read, analyzer) do
    found =
      for {path, file} <- Enum.sort(files),
          {construct, {n, offset}} <- file.constructs,
          meaning = open(catalog, construct),
          reduce: %{} do
        found ->
          Map.update(found, construct, {meaning, n, path, offset}, fn {_, more, first, at} ->
            {meaning, n + more, first, at}
          end)
      end

    found
    |> Enum.group_by(fn {_, {_, _, path, _}} -> path end)
    |> Enum.flat_map(fn {path, found} ->
      {:ok, text} = read.(path)

      for {construct, {meaning, n, _, offset}} <- found do
        {line, _column} = SdmapJs.position(text, offset)
        {name(construct), meaning, {n, path, line}}
      end
    end)
    |> Catalog.diagnostics(analyzer)
  end

  defp open(catalog, {area, _} = construct) do
    case catalog.entries do
      %{^construct => entry} -> if entry.open, do: entry.meaning
      _ -> if area in catalog.packages, do: "not in the catalog"
    end
  end

  defp name({"typescript/" <> _, name}), do: name
  defp name({"lib", name}), do: name
  defp name({area, name}), do: "#{name} of #{area}"
end

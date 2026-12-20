# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapTools.Spdx do
  @moduledoc """
  Checks that every source file declares the SPDX license of its folder.

  The identifier must appear as `SPDX-License-Identifier: <id>` within the
  first 10 lines of the file, or, for files without one, in an annotation of
  `REUSE.toml` (see `SdmapTools.Reuse`). The expected identifier comes from
  `SdmapTools.Layout.expected_license/1`. Vendored files (see
  `SdmapTools.Layout.vendored?/1`) may declare any license on the allowlist.
  """

  alias SdmapTools.{Layout, Reuse}

  @header_lines 10
  @pattern ~r/SPDX-License-Identifier:\s*([A-Za-z0-9.+-]+(?:\s+WITH\s+[A-Za-z0-9.+-]+)?)/

  @typedoc "A finding: the file path and what is wrong with it."
  @type issue ::
          {path :: String.t(), :missing}
          | {path :: String.t(), {:mismatch, found :: String.t(), expected :: String.t()}}
          | {path :: String.t(), {:vendored_license, found :: String.t()}}

  @doc """
  Checks the given files, each a `{relative_path, content}` pair, against
  their headers and the `REUSE.toml` annotations, and returns the findings
  sorted by path. The order of the input does not matter.
  """
  @spec check_files([{String.t(), binary()}], [Reuse.annotation()]) :: [issue()]
  def check_files(files, annotations \\ []) do
    files
    |> Enum.flat_map(&check_file(&1, annotations))
    |> Enum.sort()
  end

  @doc """
  The license a file declares: in its header, or else in the last matching
  `REUSE.toml` annotation. `nil` if neither declares one.
  """
  @spec license_of(String.t(), binary(), [Reuse.annotation()]) :: String.t() | nil
  def license_of(path, content, annotations),
    do: declared_license(content) || Reuse.license_for(annotations, path)

  @doc """
  Returns the license identifier declared in the header of `content`, or
  `nil` if there is none.
  """
  @spec declared_license(binary()) :: String.t() | nil
  def declared_license(content) do
    content
    |> String.split("\n", parts: @header_lines + 1)
    |> Enum.take(@header_lines)
    |> Enum.find_value(fn line ->
      case Regex.run(@pattern, line) do
        [_, id] -> id
        nil -> nil
      end
    end)
  end

  @doc """
  Lists the files under `root` that must carry a header, as sorted paths
  relative to `root`. Symbolic links are not followed.
  """
  @spec list_files(Path.t()) :: [String.t()]
  def list_files(root) do
    root
    |> walk("")
    |> Enum.sort()
  end

  defp check_file({path, content}, annotations) do
    expected = Layout.expected_license(path)

    case {license_of(path, content, annotations), Layout.vendored?(path)} do
      {nil, _} ->
        [{path, :missing}]

      {found, true} ->
        if found in Layout.allowed_licenses(), do: [], else: [{path, {:vendored_license, found}}]

      {^expected, false} ->
        []

      {found, false} ->
        [{path, {:mismatch, found, expected}}]
    end
  end

  defp walk(root, rel) do
    case File.ls(Path.join(root, rel)) do
      {:ok, names} -> Enum.flat_map(names, &visit(root, join(rel, &1), &1))
      {:error, _} -> []
    end
  end

  defp visit(root, rel, name) do
    case File.lstat(Path.join(root, rel)) do
      {:ok, %File.Stat{type: :directory}} ->
        if name in Layout.skipped_dirs(), do: [], else: walk(root, rel)

      {:ok, %File.Stat{type: :regular}} ->
        if Path.extname(name) in Layout.checked_extensions(), do: [rel], else: []

      _ ->
        []
    end
  end

  defp join("", name), do: name
  defp join(rel, name), do: rel <> "/" <> name
end

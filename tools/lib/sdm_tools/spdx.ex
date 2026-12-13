# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmTools.Spdx do
  @moduledoc """
  Checks that every source file declares the SPDX license of its folder.

  The identifier must appear as `SPDX-License-Identifier: <id>` within the
  first 10 lines of the file. The expected identifier comes from
  `SdmTools.Layout.expected_license/1`.
  """

  alias SdmTools.Layout

  @header_lines 10
  @pattern ~r/SPDX-License-Identifier:\s*([A-Za-z0-9.+-]+)/

  @typedoc "A finding: the file path and what is wrong with it."
  @type issue ::
          {path :: String.t(), :missing}
          | {path :: String.t(), {:mismatch, found :: String.t(), expected :: String.t()}}

  @doc """
  Checks the given files, each a `{relative_path, content}` pair, and returns
  the findings sorted by path. The order of the input does not matter.
  """
  @spec check_files([{String.t(), binary()}]) :: [issue()]
  def check_files(files) do
    files
    |> Enum.flat_map(&check_file/1)
    |> Enum.sort()
  end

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

  defp check_file({path, content}) do
    expected = Layout.expected_license(path)

    case declared_license(content) do
      nil -> [{path, :missing}]
      ^expected -> []
      found -> [{path, {:mismatch, found, expected}}]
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

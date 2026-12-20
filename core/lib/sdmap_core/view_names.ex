# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapCore.ViewNames do
  @moduledoc """
  The names of the map's views (`SdmapCore.Build.views/3`), kept in the cache
  as `views.txt` for the shell completion of `--view`, which reads them in
  a few milliseconds instead of starting SDMap.

  The file has one name per line, in the order of the views, the default
  view first. `sdmap build` and `sdmap run` write it; a file that already has
  the same names is left alone. It is only a hint: if it cannot be
  written, the build goes on, and `sdmap query views` gives the same names
  from the map itself.
  """

  @file_name "views.txt"

  @doc "The name of the file in the cache directory."
  @spec file_name() :: String.t()
  def file_name, do: @file_name

  @doc "Whether `name` is the file, or a temporary file of it, in the cache directory."
  @spec own_file?(String.t()) :: boolean()
  def own_file?(name), do: Regex.match?(~r/\Aviews\.txt(\.\d+\.tmp)?\z/, name)

  @doc """
  Writes `names` to the file in `cache_dir`, unless it already holds them.
  Errors are ignored.
  """
  @spec put(Path.t(), [String.t()]) :: :ok
  def put(cache_dir, names) do
    path = Path.join(cache_dir, @file_name)
    content = Enum.map_join(names, "", &(&1 <> "\n"))

    if File.read(path) != {:ok, content} do
      tmp = path <> ".#{System.unique_integer([:positive])}.tmp"

      with :ok <- File.mkdir_p(cache_dir),
           :ok <- File.write(tmp, content),
           :ok <- File.rename(tmp, path) do
        :ok
      else
        _ -> _ = File.rm(tmp)
      end
    end

    :ok
  end
end

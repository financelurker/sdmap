# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapCli.Across do
  @moduledoc """
  The contracts that meet across the maps of the user (see
  `SdmapCore.Across`), kept in `across.bin` in the user's cache folder.

  The file holds the pairs with the key of the maps they were found in:
  each map's name, the key of its built map and its `services`. A query
  reads it if the key still holds; otherwise, after `sdmap run`, `build`
  or `clean` changed a map, `ensure/1` pairs the contracts of the built
  maps again and writes it. Maps that are not built take no part.
  """

  alias SdmapCore.{Across, Config, MapCache, Plugins, QueryStore}

  @doc """
  The pairs of the user's maps: from the file if it is up to date, else
  found again and written. `nil` if there are no maps or folders.
  """
  @spec pairs([module()]) :: Across.pairs() | nil
  def pairs(plugins) do
    with {:ok, path} <- file(),
         {:ok, [_ | _] = targets} <- SdmapCli.Project.all() do
      plugins = Plugins.new(plugins)
      code = MapCache.code(plugins)

      maps =
        for {name, config_path} <- targets,
            {:ok, config} <- [Config.load(config_path)],
            {:ok, key, contracts} <- [QueryStore.contracts(config, plugins, code: code)],
            do: {name, key, config.services, contracts}

      key = Across.key(for {name, key, services, _} <- maps, do: {name, key, services})

      cond do
        # Without built maps, nothing is kept.
        maps == [] ->
          _ = File.rm(path)
          %{}

        match?({:ok, _}, cached = Across.read(path, key)) ->
          elem(cached, 1)

        true ->
          found(path, key, maps)
      end
    else
      _ -> nil
    end
  end

  @doc """
  Brings the file up to date after maps changed, so that the next query
  does not wait for it. Returns `:ok` whatever happens: without the file,
  queries pair the maps themselves.
  """
  @spec ensure([module()]) :: :ok
  def ensure(plugins) do
    _ = pairs(plugins)
    :ok
  end

  defp found(path, key, maps) do
    pairs =
      Across.pairs(
        for {name, _key, services, read} <- maps,
            {:ok, contracts} <- [read.()],
            do: {name, services, contracts}
      )

    _ = Across.write(path, key, pairs)
    pairs
  end

  defp file do
    with {:ok, dirs} <- SdmapCli.Dirs.current(), do: {:ok, Path.join(dirs.cache, "across.bin")}
  end
end

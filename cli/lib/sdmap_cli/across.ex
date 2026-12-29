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
  alias SdmapSpec.CanonicalJson

  @doc """
  The pairs of the user's maps: from the file if it is up to date, else
  found again and written. `nil` if there are no maps or folders.
  """
  @spec pairs([module()]) :: Across.pairs() | nil
  def pairs(plugins) do
    case both(plugins) do
      {pairs, _back} -> pairs
      nil -> nil
    end
  end

  @doc """
  The pairs of the user's maps as `pairs/1` gives them, and with them
  where each offered contract is met from (`SdmapCore.Across.back/1`),
  kept in the same file.
  """
  @spec both([module()]) :: {Across.pairs(), Across.back()} | nil
  def both(plugins) do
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
          {%{}, %{}}

        match?({:ok, _, _}, cached = Across.read(path, key)) ->
          {_, pairs, back} = cached
          {pairs, back}

        true ->
          found(path, key, maps)
      end
    else
      _ -> nil
    end
  end

  @doc """
  Brings the file up to date after maps changed, so that the next query
  does not wait for it, and with it the files that link the web maps of
  the user's maps (see `web/3`). Returns `:ok` whatever happens: without
  the file, queries pair the maps themselves.
  """
  @spec ensure([module()]) :: :ok
  def ensure(plugins) do
    with {:ok, targets} <- SdmapCli.Project.all() do
      {pairs, back} = both(plugins) || {%{}, %{}}

      webmaps = for {name, config_path} <- targets, dir <- webmaps(config_path), do: {name, dir}

      contracts =
        for {name, dir} <- webmaps,
            {:ok, json} <- [File.read(Path.join(dir, "uml/across.json"))],
            {:ok, contracts} <- [JSON.decode(json)],
            into: %{},
            do: {name, {dir, contracts}}

      to = to(pairs, contracts)
      from = from(back, contracts)

      for {name, dir} <- webmaps,
          do: write_web(web_file(dir), web(name, {to, from}, contracts))
    end

    :ok
  end

  @doc """
  What links the web map of map `name` to those of the user's other maps,
  `to` with where the contracts that leave each map go on, by map, and
  `contracts` with the folder and the contracts (`uml/across.json`) of
  each built web map by its map, or `nil` if it has no web map: `to`, for
  each contract of a call or message that leaves this map, by
  `map:number`, where it goes on: `[map, number, file, key, label,
  possible]` for each code that offers it there (`file`, `key` and
  `number` `nil` where that map has no web map or the code no activity),
  sorted; `from`, for each contract that this map offers and code of
  other maps leaves through, by `map:number`, where it comes from: `[map,
  number, label, possible]` for each contract there (`number` `nil` where
  that map has no web map), sorted; and the folders of the web maps it
  goes on in or comes from, relative to this one's. All are empty where no
  flow of the map goes on in another or comes from one. The
  page reads it from beside its folder, as `<folder>.across.js`, which no
  output of the map holds, so that each map's outputs stay its own; where
  a flow goes on in another map, the page reads that map's file too, so
  that each file holds only its own map's contracts.
  """
  @spec web(
          String.t(),
          {%{String.t() => map()}, %{String.t() => map()}},
          %{String.t() => {Path.t(), map()}}
        ) :: iodata() | nil
  def web(name, {to, from}, contracts) do
    with {dir, _own} <- contracts[name] do
      own = Map.get(to, name, %{})
      met = Map.get(from, name, %{})
      across(others(name, dir, Map.values(own) ++ Map.values(met), contracts), own, met)
    end
  end

  # The folders of the other web maps that the flows of map `name` go on
  # in or come from, relative to this one's.
  defp others(name, dir, lists, contracts) do
    for entries <- lists,
        [other | _] <- entries,
        other != name,
        {other_dir, _} <- [contracts[other]],
        into: %{},
        do: {other, Path.relative_to(Path.join(other_dir, "uml"), dir, force: true) <> "/"}
  end

  @doc """
  Writes beside each built web map of the configuration at `config_path`
  that has none the file that `web/3` describes, empty: the page of a map
  that is not one of the user's maps by name links to no other.
  """
  @spec alone(Path.t()) :: :ok
  def alone(config_path) do
    for dir <- webmaps(config_path),
        File.dir?(dir),
        not File.exists?(web_file(dir)),
        do: write_web(web_file(dir), across(%{}, %{}, %{}))

    :ok
  end

  @doc """
  Removes the files beside the web maps of the configuration at
  `config_path`, before its outputs are cleaned.
  """
  @spec forget(Path.t()) :: :ok
  def forget(config_path) do
    for dir <- webmaps(config_path), do: File.rm(web_file(dir))
    :ok
  end

  defp webmaps(config_path) do
    case Config.load(config_path) do
      {:ok, config} -> for %{type: "webmap", dir: dir} <- config.outputs, do: dir
      _ -> []
    end
  end

  defp across(maps, to, from),
    do: [
      "SDMAP_ACROSS(",
      CanonicalJson.encode!(%{"maps" => maps, "to" => to, "from" => from}),
      ");\n"
    ]

  # Where the contracts that each map offers are met from, by map, then by
  # `map:number`.
  defp from(back, contracts) do
    for {{map, id}, met} <- back,
        {_dir, offered} <- [contracts[map]],
        [n, _offers] <- [offered[id]],
        reduce: %{} do
      acc ->
        entries = met |> Enum.map(&caller(&1, contracts)) |> Enum.sort()
        Map.update(acc, map, %{"#{map}:#{n}" => entries}, &Map.put(&1, "#{map}:#{n}", entries))
    end
  end

  # A contract of another map that code leaves through, by its number
  # there if that map has a web map.
  defp caller(met, contracts) do
    n =
      case contracts[met.map] do
        {_dir, offered} -> with [n, _] <- offered[met.id], do: n
        nil -> nil
      end

    [met.map, n, met.name, not met.certain]
  end

  # Where the contracts that leave each map go on, by map, then by
  # `map:number`.
  defp to(pairs, contracts) do
    for {{map, id}, onward} <- pairs,
        {_dir, offered} <- [contracts[map]],
        [n, _offers] <- [offered[id]],
        reduce: %{} do
      acc ->
        offers = onward |> Enum.flat_map(&offers(&1, contracts)) |> Enum.sort()
        Map.update(acc, map, %{"#{map}:#{n}" => offers}, &Map.put(&1, "#{map}:#{n}", offers))
    end
  end

  # The code that offers `onward` in its map, or the contract alone where
  # that map has no web map.
  defp offers(onward, contracts) do
    there =
      case contracts[onward.map] do
        {_dir, offered} -> offered[onward.id]
        nil -> nil
      end

    case there do
      [_n, [_ | _] = offers] ->
        for [n, file, key, label, possible] <- offers,
            do: [onward.map, n, file, key, label, possible or not onward.certain]

      _ ->
        [[onward.map, nil, nil, nil, onward.name, not onward.certain]]
    end
  end

  # Beside the web map's folder, as the page looks for it.
  defp web_file(dir), do: dir <> ".across.js"

  defp write_web(path, nil), do: File.rm(path)

  defp write_web(path, content) do
    content = IO.iodata_to_binary(content)
    if File.read(path) != {:ok, content}, do: File.write(path, content)
  end

  defp found(path, key, maps) do
    pairs =
      Across.pairs(
        for {name, _key, services, read} <- maps,
            {:ok, contracts} <- [read.()],
            do: {name, services, contracts}
      )

    _ = Across.write(path, key, pairs)
    {pairs, Across.back(pairs)}
  end

  defp file do
    with {:ok, dirs} <- SdmapCli.Dirs.current(), do: {:ok, Path.join(dirs.cache, "across.bin")}
  end
end

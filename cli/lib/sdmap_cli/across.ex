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
  alias SdmapReach.Words
  alias SdmapSpec.CanonicalJson

  @doc """
  The pairs of the user's maps (`SdmapCore.Across.pairs/1`) and where each
  offered contract is met from (`SdmapCore.Across.back/1`), and the names of
  the maps of which some was not read: from the file
  if it is up to date, else found again and written. `nil` if there are no
  maps or folders.
  """
  @spec both([module()]) :: {Across.pairs(), Across.back(), [String.t()]} | nil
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
          {%{}, %{}, []}

        match?({:ok, _, _, _}, cached = Across.read(path, key)) ->
          {_, pairs, back, unread} = cached
          {pairs, back, unread}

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
      {pairs, back, unread} = both(plugins) || {%{}, %{}, []}

      webmaps =
        for {name, config_path} <- targets, dir <- outputs(config_path, "webmap"), do: {name, dir}

      contracts =
        for {name, dir} <- webmaps,
            {:ok, json} <- [File.read(Path.join(dir, "uml/across.json"))],
            {:ok, contracts} <- [JSON.decode(json)],
            into: %{},
            do: {name, {dir, contracts}}

      to = to(pairs, contracts)
      from = from(back, contracts)

      for {name, dir} <- webmaps,
          do: write_web(web_file(dir), web(name, {to, from}, contracts, name in unread))

      mermaids =
        for {name, config_path} <- targets,
            dir <- outputs(config_path, "mermaid"),
            do: {name, dir}

      diagrams =
        for {name, dir} <- mermaids,
            {:ok, json} <- [File.read(Path.join(dir, "across.json"))],
            {:ok, diagrams} <- [JSON.decode(json)],
            into: %{},
            do: {name, {dir, diagrams}}

      for {name, dir} <- mermaids,
          do: write_web(mermaid_file(dir), mermaid(name, pairs, diagrams, unread != []))
    end

    :ok
  end

  @doc """
  What links the Mermaid diagrams of map `name` to those of the user's
  other maps, as Markdown, or `nil` if the map has no Mermaid diagrams:
  for each sequence diagram whose flow leaves the map through a contract,
  however deep, that contract (`(possible)` where the flow only may reach
  it), with the diagrams of the other maps that it goes on in
  (`→ one of:` where several maps offer a request, `→ each of:` where
  several hear a message, `(possible)` where they only may meet), or `(no
  provider among the maps)`, for a message `(no listener among the maps)`, possibly if
  some of them was not read in full
  (`unread?`). `pairs` are those of `both/1`, `diagrams`
  the folder and the diagrams (`across.json`) of each map's Mermaid output
  by its map. Written beside the folder, as `<folder>.across.md`, so that
  each map's outputs stay its own.
  """
  @spec mermaid(String.t(), Across.pairs(), %{String.t() => {Path.t(), map()}}, boolean()) ::
          iodata() | nil
  def mermaid(name, pairs, diagrams, unread?) do
    with {dir, %{"sequences" => sequences}} <- diagrams[name] do
      sections = sections(sequences, {name, unread?}, pairs, dir, diagrams)

      [
        "# ",
        md(name),
        ": flows into other maps\n\n",
        "Where the flow of a sequence diagram leaves the map, the diagrams of the other\n",
        "maps that it goes on in. `sdmap diagram sequence` draws a flow across maps whole.\n",
        if(sections == [], do: "\nNo flow of the map goes on in another map.\n", else: sections)
      ]
    end
  end

  # A section for each sequence diagram whose flow goes on in other maps.
  defp sections(sequences, name, pairs, dir, diagrams) do
    for {file, %{"name" => entry, "leaves" => leaves}} <-
          Enum.sort_by(sequences, fn {file, s} -> {s["name"], file} end),
        lines = Enum.flat_map(leaves, &leaf(&1, name, pairs, dir, diagrams)),
        lines != [] do
      ["\n## [", md(entry), "](", Path.join(Path.basename(dir), file), ")\n\n", lines]
    end
  end

  # A contract that a flow crosses: where it goes on, if it leaves the map.
  defp leaf(
         [id, technology, contract, concept, open, happens],
         {name, unread?},
         pairs,
         dir,
         diagrams
       ) do
    label = [
      "«",
      md(technology || "?"),
      "» ",
      md(contract),
      if(happens == "always", do: [], else: [" (", happens, ")"])
    ]

    case Map.get(pairs, {name, id}, []) do
      [] when open ->
        ["- ", label, " (", unserved(concept, unread?), ")\n"]

      [] ->
        []

      [onward] ->
        ["- ", label, " → ", onward_text(onward, dir, diagrams), "\n"]

      onward ->
        ways = if concept == "message", do: "each of:", else: "one of:"

        [
          ["- ", label, " → ", ways, "\n"]
          | for(o <- onward, do: ["  - ", onward_text(o, dir, diagrams), "\n"])
        ]
    end
  end

  defp unserved("message", unread?), do: Words.unserved("publishes", unread?, "among the maps")
  defp unserved(_concept, unread?), do: Words.unserved("requests", unread?, "among the maps")

  # The map a flow goes on in and its diagrams that start where it does.
  defp onward_text(onward, dir, diagrams) do
    possible = if onward.certain, do: [], else: [" (possible)"]
    label = ["«", md(onward.technology), "» ", md(onward.name)]

    files =
      case diagrams[onward.map] do
        {other, %{"entries" => entries}} ->
          for file <- Map.get(entries, onward.id, []),
              do: Path.relative_to(Path.join(other, file), Path.dirname(dir), force: true)

        _ ->
          []
      end

    links =
      case files do
        [] -> label
        _ -> files |> Enum.map(&["[", label, "](", &1, ")"]) |> Enum.intersperse(", ")
      end

    ["map ", md(onward.map), ": ", links, possible]
  end

  defp md(text), do: SdmapMermaid.Markdown.escape(text)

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
  goes on in or comes from, relative to this one's; `unread` if some of this
  map was not read (`unread?`). The first three are empty where no
  flow of the map goes on in another or comes from one. The
  page reads it from beside its folder, as `<folder>.across.js`, which no
  output of the map holds, so that each map's outputs stay its own; where
  a flow goes on in another map, the page reads that map's file too, so
  that each file holds only its own map's contracts.
  """
  @spec web(
          String.t(),
          {%{String.t() => map()}, %{String.t() => map()}},
          %{String.t() => {Path.t(), map()}},
          boolean()
        ) :: iodata() | nil
  def web(name, {to, from}, contracts, unread?) do
    with {dir, _own} <- contracts[name] do
      own = to |> Map.get(name, %{}) |> by_name(4)
      met = from |> Map.get(name, %{}) |> by_name(2)
      others = others(name, dir, Map.values(own) ++ Map.values(met), contracts)
      across(others, own, met, if(unread?, do: %{"unread" => true}, else: %{}))
    end
  end

  # The entries of each element by their map, those that its web map shows
  # first, then by the name `at`: their numbers say nothing of an order.
  defp by_name(lists, at) do
    Map.new(lists, fn {element, entries} ->
      {element, Enum.sort_by(entries, &{hd(&1), Enum.at(&1, 1) == nil, Enum.at(&1, at), &1})}
    end)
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
  Writes beside each built web map and Mermaid output of the
  configuration at `config_path` that has none the file that `web/3` or
  `mermaid/3` describes, empty: a map that is not one of the user's maps
  by name links to no other.
  """
  @spec alone(Path.t()) :: :ok
  def alone(config_path) do
    for dir <- outputs(config_path, "webmap"),
        File.dir?(dir),
        not File.exists?(web_file(dir)),
        do: write_web(web_file(dir), across(%{}, %{}, %{}))

    with {:ok, %{name: name}} <- Config.load(config_path) do
      for dir <- outputs(config_path, "mermaid"),
          File.dir?(dir),
          not File.exists?(mermaid_file(dir)),
          do:
            write_web(
              mermaid_file(dir),
              mermaid(name, %{}, %{name => {dir, %{"sequences" => %{}}}}, false)
            )
    end

    :ok
  end

  @doc """
  Removes the files beside the web maps and Mermaid outputs of the
  configuration at `config_path`, before its outputs are cleaned.
  """
  @spec forget(Path.t()) :: :ok
  def forget(config_path) do
    for dir <- outputs(config_path, "webmap"), do: File.rm(web_file(dir))
    for dir <- outputs(config_path, "mermaid"), do: File.rm(mermaid_file(dir))
    :ok
  end

  # The folders of the outputs of a type.
  defp outputs(config_path, type) do
    case Config.load(config_path) do
      {:ok, config} -> for %{type: ^type, dir: dir} <- config.outputs, do: dir
      _ -> []
    end
  end

  defp across(maps, to, from, more \\ %{}),
    do: [
      "SDMAP_ACROSS(",
      CanonicalJson.encode!(Map.merge(more, %{"maps" => maps, "to" => to, "from" => from})),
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
        entries = Enum.map(met, &caller(&1, contracts))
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
        offers = Enum.flat_map(onward, &offers(&1, contracts))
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

  # Beside the folder of the Mermaid output.
  defp mermaid_file(dir), do: dir <> ".across.md"

  defp write_web(path, nil), do: File.rm(path)

  defp write_web(path, content) do
    content = IO.iodata_to_binary(content)
    if File.read(path) != {:ok, content}, do: File.write(path, content)
  end

  defp found(path, key, maps) do
    found =
      for {name, _key, services, read} <- maps,
          {:ok, contracts, unread?} <- [read.()],
          do: {{name, services, contracts}, unread?}

    pairs = found |> Enum.map(&elem(&1, 0)) |> Across.pairs()
    unread = for {{name, _, _}, true} <- found, do: name
    _ = Across.write(path, key, pairs, unread)
    {pairs, Across.back(pairs), unread}
  end

  defp file do
    with {:ok, dirs} <- SdmapCli.Dirs.current(), do: {:ok, Path.join(dirs.cache, "across.bin")}
  end
end

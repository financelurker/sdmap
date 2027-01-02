# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapCli.Query do
  @moduledoc """
  `sdmap query`: answers small questions about the built map (see
  `SdmapCore.Query`) without building it.

      sdmap query find TERM [--type T]... [--limit N]
      sdmap query show ELEMENT
      sdmap query links ELEMENT [--direction in|out|both] [--type LINK]... [--depth N] [--limit N]
      sdmap query entries [--type T]... [--technology T]... [--exported] [--limit N]
      sdmap query chain ELEMENT [--depth N] [--limit N]
      sdmap query impact ELEMENT [--limit N] [--color auto|always|never]
      sdmap query path FROM TO [--depth N] [--limit N] [--color auto|always|never]
      sdmap query views
      sdmap query similar ELEMENT [--limit N]
      sdmap query family ELEMENT [--limit N]
      sdmap query complete WORD [--limit N]

  and for all of them `[--format text|json] [--config FILE]`, and but for
  `views`, `similar` and `family` `[--view NAME]`.

  `similar` lists the data structures that hold the same data as ELEMENT
  (a class, a table or a message): first those the facts of the map join
  to it (`maps`, `copies` and `represents` links, marked `proven`), then
  the estimates of the map's inferencers (`inferences` of kind `similar`,
  see the `similarity` inferencer), the highest value first, shown as
  `~ 0.83`. A value is how well the fields of the two structures match,
  not a probability. It looks at the whole map, not a view. Then come the
  structures of other maps that a contract carrying ELEMENT meets, carried
  there in the same role (`across`, see `SdmapCli.Similar.across/4`),
  `possible` where the contracts only may meet; their fields pair by
  name. Estimates and families compare the structures of one map.

  `family` lists the families of data structures that hold ELEMENT
  (`inferences` of kind `family`), the highest value first: each with its
  structures and its meanings, the fields that hold one meaning in each
  structure (`-` where a structure has none), as a matrix.

  `impact` shows what an element (a method, a contract, or a class, bean
  or data type for its methods or operations) sets off and what sets it
  off, as two flat lists over the whole map, without a depth: the
  `upstream triggers`, the entries of the map from which it can be
  reached, and the `downstream effects`, every contract it reads, writes,
  requests and sends to, directly or further on; for a class, a data
  type or a table also the `information`: the interactions that carry
  its data and the parts of the user interface that present it. `path` shows what lies
  between two elements, such as a trigger and an effect of `impact`: the
  effects on the way, the decisions that must hold, and the side exits.
  Both read the whole map, in any view; the view names the methods only.
  Their text has ANSI colors on a terminal that takes them (`--color
  auto`, the default; see `SdmapCli.Help.terminal/1`), or with `--color
  always`; never with `--color never`. See `SdmapCli.Query.Impact` for
  their output.

  `complete` is for the Bash completion (`cli/shell/sdmap-completion.sh`):
  the names and keys of the elements in the view that start with WORD,
  ignoring case, one per line as they are, so that the shell can insert
  them (see `SdmapCore.Query.complete/3`). If there are more than `--limit`,
  a last line `# N results, showing M; common prefix:` gives, after a tab,
  the prefix they all share.

  `views` lists the views of the map, the default first: their names,
  layers and abstractions.

  `--view` names a view of the map, as in the web map; without it, the
  first view (`augmented` if the map has abstractions). A query sees the
  map as `SdmapCli.View` describes: projected onto the view, and of the code
  only the public and protected types and members.

  The map comes only from the map cache, which `sdmap build` and `sdmap run`
  fill; without it, the query fails at once with `no_map` (exit code 2)
  instead of analyzing, which can take minutes.

  `text` (the default) prints one line per element, in columns aligned
  for reading (`SdmapCli.Columns`), and a last line starting with `#` if the list was cut. Text
  from the map comes from the analyzed code: control characters in it are
  written as `\\u{…}` escapes and long values are cut, so that it cannot
  change the terminal or the line format. `json` prints one canonical JSON
  document, `{"format": "sdmap-query/2", "maps", "query", "results",
  "total", "truncated"}`, with elements in the form of the map schema;
  `maps` names each answering map with its title and sources, and each
  result names its map.

  `run_maps/3` asks several maps (all of them, or those of `--map`): a
  list gives each map's results under its name, a question about one
  element is answered by the one map that has it (`SdmapCore.Query.Maps`).
  """

  alias SdmapCli.Query.Impact, as: ImpactOutput
  alias SdmapCore.Query
  alias SdmapCore.Query.{Aspects, Dispatched, Impact, Index, Maps}
  alias SdmapReach.{Concurrent, Flow, Words}
  alias SdmapSdk.{Element, Link}
  alias SdmapSpec.CanonicalJson
  alias SdmapUml.Gaps

  @format "sdmap-query/2"
  @commands ~w(find show links entries chain impact path aspects views similar family complete)
  @max_limit 1000
  @max_depth 5
  @max_chain_depth 20
  @chain_depth 8
  @max_text 200
  # Wider cells, such as long keys of methods, do not widen their column.
  @max_column 48

  # The queries of estimates, which read the map cache.
  @estimates ["similar", "family"]

  @doc "The options of `sdmap query`."
  @spec options() :: keyword()
  def options,
    do: [
      config: :string,
      map: [:string, :keep],
      format: :string,
      limit: :integer,
      type: [:string, :keep],
      technology: [:string, :keep],
      exported: :boolean,
      direction: :string,
      depth: :integer,
      view: :string,
      color: :string,
      details: :boolean,
      verbose: :boolean,
      no_cross: :boolean,
      from_map: :string,
      to_map: :string
    ]

  @doc """
  Checks the parsed arguments of `sdmap query`: the subcommand, its one
  argument (if it takes one) and the options it allows. Returns the query.
  """
  @spec check(keyword(), [String.t()]) :: {:ok, map()} | {:error, String.t()}
  def check(opts, args) do
    with {:ok, command, arg} <- command(args),
         :ok <- allowed(command, opts),
         {:ok, format} <- one_of(Keyword.get(opts, :format, "text"), ~w(text json), "--format"),
         {:ok, direction} <-
           one_of(Keyword.get(opts, :direction, "out"), ~w(in out both), "--direction"),
         {:ok, color} <-
           one_of(Keyword.get(opts, :color, "auto"), ~w(auto always never), "--color"),
         :ok <- in_range(Keyword.get(opts, :limit, 50), @max_limit, "--limit"),
         :ok <- in_range(Keyword.get(opts, :depth, 1), max_depth(command), "--depth") do
      {:ok,
       %{
         command: command,
         arg: arg,
         format: format,
         direction: String.to_existing_atom(direction),
         limit: Keyword.get(opts, :limit, 50),
         depth: Keyword.get(opts, :depth, default_depth(command)),
         types: opts |> Keyword.get_values(:type) |> Enum.sort() |> Enum.uniq(),
         technologies: opts |> Keyword.get_values(:technology) |> Enum.sort() |> Enum.uniq(),
         exported: Keyword.get(opts, :exported, false),
         view: opts[:view],
         color: color,
         details: Keyword.get(opts, :details, false),
         verbose: Keyword.get(opts, :verbose, false),
         config: opts[:config],
         maps: maps(opts),
         from_map: opts[:from_map],
         to_map: opts[:to_map],
         cross: not Keyword.get(opts, :no_cross, false),
         across: nil
       }}
    end
  end

  @doc """
  Resolves `--color auto` of `impact` and `path` for the terminal of
  standard output (see `SdmapCli.Help.terminal/1`): returns the arguments
  with the answer added as `--color always|never`, for the server,
  and the query with it. Other queries are returned as they are.
  """
  @spec with_color([String.t()], map()) :: {[String.t()], map()}
  def with_color(args, %{command: c, color: "auto"} = query) when c in ["impact", "path"] do
    color = if SdmapCli.Help.terminal(:stdio).color, do: "always", else: "never"
    {args ++ ["--color", color], %{query | color: color}}
  end

  def with_color(args, query), do: {args, query}

  @deep ["chain", "path"]

  # The maps of --map; with --from-map or --to-map, those maps too, so
  # that the elements of path are looked for there.
  defp maps(opts) do
    case Keyword.get_values(opts, :map) do
      [] -> []
      names -> Enum.uniq(names ++ Enum.reject([opts[:from_map], opts[:to_map]], &is_nil/1))
    end
  end

  defp max_depth(c) when c in @deep, do: @max_chain_depth
  defp max_depth(_command), do: @max_depth

  defp default_depth(c) when c in @deep, do: @chain_depth
  defp default_depth(_command), do: 1

  @with_element ["find", "show", "links", "chain", "impact", "aspects", "similar", "family"]

  defp command([c, arg]) when c in @with_element, do: {:ok, c, arg}
  defp command(["path", from, to]), do: {:ok, "path", [from, to]}
  defp command(["path" | _]), do: {:error, "query path needs exactly two elements: FROM TO"}
  defp command([c]) when c in ["entries", "views"], do: {:ok, c, nil}
  defp command(["complete", word]), do: {:ok, "complete", word}
  defp command(["complete" | _]), do: {:error, "query complete needs exactly one WORD"}

  defp command([c | _]) when c in @with_element,
    do: {:error, "query #{c} needs exactly one #{if c == "find", do: "TERM", else: "ELEMENT"}"}

  defp command([c | _]) when c in ["entries", "views"],
    do: {:error, "query #{c} takes no arguments"}

  defp command(_), do: {:error, "query needs one of: #{Enum.join(@commands, ", ")}"}

  @only %{
    "show" => [
      :limit,
      :type,
      :direction,
      :depth,
      :technology,
      :exported,
      :verbose,
      :color,
      :details,
      :cross
    ],
    "find" => [:direction, :depth, :technology, :exported, :verbose, :color, :details, :no_cross],
    "entries" => [:direction, :depth, :verbose, :color, :details, :no_cross],
    "links" => [:technology, :exported, :verbose, :color, :details, :no_cross],
    "chain" => [:type, :direction, :technology, :exported, :color, :details],
    "impact" => [:type, :direction, :depth, :technology, :exported],
    "path" => [:type, :direction, :technology, :exported, :details],
    "aspects" => [
      :type,
      :direction,
      :depth,
      :technology,
      :exported,
      :verbose,
      :color,
      :details,
      :no_cross
    ],
    "views" => [
      :limit,
      :type,
      :direction,
      :depth,
      :technology,
      :exported,
      :verbose,
      :view,
      :color,
      :details,
      :cross
    ],
    "similar" => [
      :type,
      :direction,
      :depth,
      :technology,
      :exported,
      :verbose,
      :view,
      :color,
      :details,
      :cross
    ],
    "family" => [
      :type,
      :direction,
      :depth,
      :technology,
      :exported,
      :verbose,
      :view,
      :color,
      :details,
      :cross
    ],
    "complete" => [
      :type,
      :direction,
      :depth,
      :technology,
      :exported,
      :verbose,
      :color,
      :details,
      :no_cross
    ]
  }

  # The options of path alone.
  @path_only [:from_map, :to_map]

  defp allowed(command, opts) do
    not_here = if command == "path", do: @only[command], else: @only[command] ++ @path_only

    case Enum.find(not_here, &Keyword.has_key?(opts, &1)) do
      nil ->
        :ok

      option ->
        {:error,
         "query #{command} has no option --#{String.replace(to_string(option), "_", "-")}"}
    end
  end

  defp one_of(value, allowed, option) do
    if value in allowed,
      do: {:ok, value},
      else: {:error, "#{option} must be one of #{Enum.join(allowed, ", ")}"}
  end

  defp in_range(value, max, option) do
    if value in 1..max, do: :ok, else: {:error, "#{option} must be from 1 to #{max}"}
  end

  @typedoc """
  Where a query gets its map from: given the configuration path and the
  `--view` option (or `nil`), the head of the map document (name,
  sources), the view, all views of the map, the elements and links in that view
  (either the lists, or an index as `elements` with `links` empty), the
  whole map in the same form with the function that gives the element
  showing an element in the view (for `chain` in a view with
  abstractions), whether the map is stale, and a function to call when the query is
  done; or why there is none.
  """
  @type source ::
          (Path.t(), String.t() | nil ->
             {:ok,
              %{
                map: map(),
                view: SdmapCli.View.t(),
                views: [SdmapCli.View.t()],
                elements: SdmapCore.Query.map_data(),
                links: [SdmapSdk.Link.t()],
                whole: %{
                  elements: SdmapCore.Query.map_data(),
                  links: [SdmapSdk.Link.t()],
                  owner: (String.t() -> SdmapSdk.Element.t() | nil)
                },
                stale: boolean(),
                done: (-> :ok)
              }}
             | {:error, [SdmapSdk.Diagnostic.t()] | String.t()})

  @doc """
  Runs a checked query on the map of the configuration, from the cache.
  Writes the answer to standard output and problems to standard error;
  returns the exit code.
  """
  @spec run(map(), [module()], (SdmapSdk.Diagnostic.t() -> :ok)) :: non_neg_integer()
  def run(query, plugins, _print) do
    {code, out, err} = answer_one(query, plugins, {:disk, []})
    IO.write(out)
    IO.write(:stderr, err)
    code
  end

  @doc """
  The answer to a checked query on the map of the configuration, from the
  query index in the cache or else the map cache: exit code, standard
  output and standard error.
  """
  @spec answer(map(), [module()]) :: {non_neg_integer(), iodata(), iodata()}
  def answer(%{command: command} = query, plugins) when command in @estimates,
    # The query index keeps no estimates: these read the map cache.
    do: execute(query, direct(plugins))

  def answer(query, plugins) do
    SdmapCli.Store.answer(query.config, plugins, &execute(query, stored(&1)), fn ->
      execute(query, direct(plugins))
    end)
  end

  @doc """
  The map from the query index in the cache (see `SdmapCore.QueryStore`),
  which `sdmap build` writes: each question reads only the rows it needs.
  """
  @spec stored(SdmapCore.QueryStore.t()) :: source()
  def stored(store) do
    fn _path, view_name ->
      with {:ok, view} <- SdmapCli.View.select(Enum.map(store.views, & &1.view), view_name) do
        %{index: index} = Enum.find(store.views, &(&1.view == view))

        {:ok,
         %{
           map: store.map,
           view: view,
           views: Enum.map(store.views, & &1.view),
           elements: index,
           links: [],
           whole: %{
             elements: store.index,
             links: [],
             owner: &Index.element(index, Index.shadow(index, &1))
           },
           stale: false,
           done: fn -> :ok end
         }}
      end
    end
  end

  @doc """
  The map from the cache, read for this one query and projected onto the
  one view. Building an index would cost more than one query over the
  lists saves.
  """
  @spec direct([module()]) :: source()
  def direct(plugins) do
    fn config_path, view_name ->
      with {:ok, config, built} <- SdmapCore.build_map(config_path, plugins, cache: :only),
           views = SdmapCore.Build.views(config.views, built.elements, built.links),
           {:ok, view} <- SdmapCli.View.select(views, view_name) do
        # With what the dispatched calls reach, as the query index has it.
        marked = Dispatched.mark(built.links, built.call_targets)

        {elements, links, shadows} =
          SdmapCli.View.project_with_shadows(built.elements, marked, view)

        by_id = Map.new(elements, &{&1.id, &1})

        {:ok,
         %{
           map: built.map,
           view: view,
           views: views,
           elements: elements,
           links: links,
           whole: %{
             elements: built.elements,
             links: marked,
             owner: &Map.get(by_id, Map.get(shadows, &1, &1))
           },
           inferencers: built.map["inferencers"],
           inferences: built.inferences,
           stale: false,
           done: fn -> :ok end
         }}
      end
    end
  end

  @doc """
  Runs a checked query with the map from `source`. Returns the exit code,
  what goes to standard output and what goes to standard error. A stale
  map (see `SdmapCore.Server`) is still used; standard error says so, and
  the JSON answer has `"stale": true`.
  """
  @spec execute(map(), source()) :: {non_neg_integer(), iodata(), iodata()}
  def execute(query, source) do
    case source.(query.config, query.view) do
      {:ok, found} ->
        try do
          answer_with(query, found)
        after
          found.done.()
        end

      {:error, diagnostics} when is_list(diagnostics) ->
        {2, [], Enum.map(diagnostics, &[SdmapCli.format(&1), "\n"])}

      {:error, message} when is_binary(message) ->
        {2, [], ["error: ", message, "\n"]}
    end
  end

  defp answer_with(query, found) do
    case outcome(query, found) do
      {:ok, query, results, total, note} ->
        round_trip(query, results) ||
          {0, render(query.format, query, found.map, results, total, found.stale),
           [stale_warning(found.stale), note]}

      {:error, reason} ->
        {2, [], error_text(query, reason)}
    end
  end

  defp outcome(query, found) do
    # Asked for a view without abstractions, entries list the API of code too;
    # without --view, a map without abstractions (a library) keeps the
    # fallback and its note.
    code = query.view != nil and found.view.abstractions == []
    query = Map.merge(query, %{view: found.view.name, code: code})

    case respond(query, found) do
      {:ok, results, total} -> {:ok, query, results, total, []}
      {:ok, results, total, note} -> {:ok, query, results, total, note}
      {:error, reason} -> {:error, reason}
    end
  end

  defp error_text(query, {:no_start, element}),
    do:
      "error: query #{query.command} cannot start from #{text(element.key)}, a " <>
        "#{element.type}; name a method, a contract (such as an endpoint, a channel or " <>
        "a table), a class, a bean or a data type [unsupported_start]\n"

  defp error_text(_query, {:not_found, ref}),
    do: "error: no element #{text(ref)} in the map [unknown_element]\n"

  defp error_text(_query, {:ambiguous, ref, candidates}), do: ambiguous_text(ref, candidates)

  @doc """
  The error for a reference that names several elements of one map, with
  a line for each, as `query` and `diagram` report it.
  """
  @spec ambiguous_text(String.t(), [Element.t()]) :: String.t()
  def ambiguous_text(ref, candidates),
    do:
      "error: #{text(ref)} names several elements; use TYPE:NAME, TYPE:KEY or an id [ambiguous_element]\n" <>
        Enum.map_join(candidates, "", &("  " <> element_line(&1) <> "\n"))

  @doc """
  The maps a query asks, as `{name, configuration}`: the configuration of
  `--config` (with the name `nil`), the maps of `--map`, or else all maps
  of the user, sorted by name (see `SdmapCli.Project`).
  """
  @spec targets(map()) ::
          {:ok, [{String.t() | nil, Path.t()}]} | {:error, SdmapSdk.Diagnostic.t() | String.t()}
  def targets(%{config: config} = query) when is_binary(config) do
    cond do
      ends(query) != [] ->
        {:error, "--config names the map itself; leave out --from-map and --to-map"}

      query.maps != [] ->
        {:error, "--config names the map itself; leave out --map"}

      true ->
        {:ok, [{nil, Path.expand(config)}]}
    end
  end

  def targets(%{maps: []} = query) do
    with {:ok, _} <- named_ends(query), do: SdmapCli.Project.all()
  end

  def targets(%{maps: names}), do: SdmapCli.Project.named(names)

  # The maps of --from-map and --to-map must exist, even when all maps are
  # asked.
  defp named_ends(query) do
    case ends(query) do
      [] -> {:ok, []}
      names -> SdmapCli.Project.named(names)
    end
  end

  defp ends(query),
    do:
      [Map.get(query, :from_map), Map.get(query, :to_map)]
      |> Enum.reject(&is_nil/1)
      |> Enum.uniq()

  # The queries that list what each map has; the others start from an
  # element (`find` searches, so it lists).
  @lists ["find", "entries", "views", "complete"]

  # A map not acquired or not built yet.
  @not_built [:missing_snapshot, :no_map]

  @doc """
  Runs a checked query on several maps, `[{name, configuration}]` sorted by
  name, each from its cache as `run/3` does, without a server. Writes the
  answer and returns the exit code.

  A list (`find`, `entries`, `views`) has the answer of each map: in text
  under a line with the map's name, indented, for the maps with results;
  in JSON as one document with the maps and their results, each result
  naming its map. `--limit` holds for each map. `complete` gives the
  references of all maps together, sorted, as one map would.

  A question about an element is answered by the one map that has it
  (see `SdmapCore.Query.Maps`), under its name; if several have it, or
  none, the error says so. Maps that are not built are skipped and named.
  """
  @spec run_maps(map(), [{String.t(), Path.t()}], [module()]) :: non_neg_integer()
  def run_maps(query, targets, plugins) do
    {code, out, err} = answer_maps(query, targets, plugins, fn _name, _path -> {:disk, []} end)
    IO.write(out)
    IO.write(:stderr, err)
    code
  end

  @typedoc """
  Where the answers of a map come from: a source (as from a server that
  keeps the map), or the disk, with a note for standard error.
  """
  @type map_source :: {:loaded, source()} | {:disk, iodata()}

  @doc """
  The answer of several maps, as `run_maps/3` gives it, where
  `source_of.(name, configuration)` says where each map answers from:
  exit code, standard output and standard error.
  """
  @spec answer_maps(map(), [{String.t(), Path.t()}], [module()], (String.t(), Path.t() ->
                                                                    map_source())) ::
          {non_neg_integer(), iodata(), iodata()}
  def answer_maps(query, targets, plugins, source_of) do
    query = crossing(query, plugins, source_of)

    outcomes =
      for {name, config} <- targets do
        query = %{query | config: config}

        outcome =
          case source_of.(name, config) do
            {:loaded, source} when query.command not in @estimates -> evaluate(query, source)
            {:loaded, _source} -> on_map(query, plugins)
            {:disk, note} -> warned(on_map(query, plugins), note)
          end

        {name, outcome}
      end

    crossed(query, fn -> combine(query, outcomes) end)
  end

  @doc """
  The answer to a query on one map, from `source` (see `answer_maps/4`)
  or else from disk: exit code, standard output and standard error.
  """
  @spec answer_one(map(), [module()], map_source(), (String.t(), Path.t() -> map_source())) ::
          {non_neg_integer(), iodata(), iodata()}
  def answer_one(query, plugins, source, source_of \\ fn _name, _path -> {:disk, []} end) do
    query = crossing(query, plugins, source_of)
    crossed(query, fn -> answer_one_map(query, plugins, source) end)
  end

  defp answer_one_map(%{command: command} = query, _plugins, {:loaded, source})
       when command not in @estimates,
       do: execute(query, source)

  defp answer_one_map(query, plugins, {:loaded, _source}), do: answer(query, plugins)

  defp answer_one_map(query, plugins, {:disk, note}) do
    {code, out, err} = answer(query, plugins)
    {code, out, [note, err]}
  end

  # The questions that follow a flow into other maps.
  @crossing ["impact", "chain", "path", "show", "links", "similar", "family"]

  @doc """
  The query with what it needs to follow its flow into the other maps of
  the user (`across`): their pairs (`SdmapCli.Across`), whether some of one was not read, their names by
  configuration, where each answers from (`source_of`, as for
  `answer_maps/4`) and how to open one. Unchanged for --config, with
  `cross: false`, for other commands than `chain`, `impact`, `path`,
  `show` and `links`, which name where a contract meets others (`back`),
  and `similar` and `family`, which name structures of other maps that
  contracts prove the same data, or where no map meets another. Maps opened stay open until `crossed/2`.
  """
  @spec crossing(map(), [module()], (String.t(), Path.t() -> map_source())) :: map()
  def crossing(%{command: command, cross: true} = query, plugins, source_of)
      when command in @crossing do
    with {:ok, targets} <- SdmapCli.Project.all(),
         names = Map.new(targets, fn {name, path} -> {path, name} end),
         true <- Map.has_key?(names, Path.expand(query.config || "")) or query.config == nil,
         {pairs, back, unread} when map_size(pairs) > 0 <- SdmapCli.Across.both(plugins) do
      across = %{
        pairs: pairs,
        back: back,
        unread: unread != [],
        names: names,
        paths: Map.new(targets),
        open: &open_map(&1, &2, plugins, source_of)
      }

      %{query | across: across}
    else
      _ -> query
    end
  end

  def crossing(query, _plugins, _source_of), do: query

  @doc "Runs `fun`, then closes the maps that following the flow of `query` opened."
  @spec crossed(map(), (-> result)) :: result when result: term()
  def crossed(%{across: nil}, fun), do: fun.()

  def crossed(_query, fun) do
    fun.()
  after
    for done <- Process.delete(:sdmap_across_done) || [], do: done.()
    for {{:sdmap_across, _} = key, _} <- Process.get(), do: Process.delete(key)
  end

  # The map `name` in the whole, opened once for the question.
  defp open_map(name, path, plugins, source_of) do
    case Process.get({:sdmap_across, name}) do
      nil ->
        opened = opened(source_of.(name, path), path, plugins)
        Process.put({:sdmap_across, name}, opened)
        opened

      opened ->
        opened
    end
  end

  defp opened({:loaded, source}, path, _plugins), do: found(source.(path, nil))

  defp opened({:disk, _note}, path, plugins) do
    with {:ok, config} <- SdmapCore.Config.load(path),
         {:ok, store} <- SdmapCore.QueryStore.open(config, SdmapCore.Plugins.new(plugins)) do
      on_done(fn -> SdmapCore.QueryStore.close(store) end)
      found(stored(store).(path, nil))
    else
      _ -> {:error, :not_built}
    end
  end

  defp found({:ok, found}) do
    on_done(found.done)
    {:ok, found}
  end

  defp found(_error), do: {:error, :not_built}

  defp on_done(fun),
    do: Process.put(:sdmap_across_done, [fun | Process.get(:sdmap_across_done, [])])

  # The answer of `q` in the other map `name` for its element `id`, for
  # `SdmapCore.Query.Maps`.
  defp ask_map(q, name, id) do
    with {:ok, found} <- q.across.open.(name, q.across.paths[name]),
         {:ok, [result], _total} <-
           %{q | arg: id, across: nil, config: q.across.paths[name]}
           |> Map.put(:sent, true)
           |> respond(found) do
      {:ok, result}
    else
      {:error, reason} -> {:error, reason}
      _ -> {:error, :not_built}
    end
  end

  defp followed_chain(q, start, items) do
    ask = fn map, id ->
      with {:ok, found} <- q.across.open.(map, q.across.paths[map]),
           {:ok, items, _all} <-
             respond(%{q | arg: id, across: nil, config: q.across.paths[map]}, found) do
        {:ok, items}
      else
        {:error, reason} -> {:error, reason}
      end
    end

    across_steps(q.across, q.config, start, items, ask)
  end

  @doc """
  The steps of a chain from `start` in the map of the configuration
  `config`, followed into the other maps (`across`, see `crossing/3`):
  after a step that leaves its map, a step `%{crossing: step}` for each
  map it goes on in (see `SdmapCore.Query.Maps.follow/5`) with the steps
  there one level deeper, and `%{one_of: maps}` before several maps that
  offer one request. Each step names its `map`. `ask.(map, id)` gives the
  chain of another map from its element `id`.
  """
  @spec across_steps(map(), Path.t(), Element.t(), [map()], (String.t(), String.t() ->
                                                               {:ok, [map()]}
                                                               | {:error, term()})) :: [map()]
  def across_steps(across, config, start, items, ask) do
    case across.names[Path.expand(config)] do
      nil ->
        items

      name ->
        ways = %{pairs: across.pairs, leaves: &leaving/1, ask: ask}

        name
        |> Maps.follow(start.id, items, ways)
        |> flatten(0, [])
        |> Enum.map(&unread(&1, across))
    end
  end

  defp unread(%{end: "no_provider_maps"} = step, across), do: %{step | unread: across.unread}
  defp unread(step, _across), do: step

  defp leaving(items), do: for(s <- items, leaves?(s), do: s.element.id)

  # The steps of a followed chain, each map's after the step it goes on at,
  # `depth` deeper and as `later` as that step.
  defp flatten(%{map: map, answer: items, onward: onward}, depth, later) do
    Enum.flat_map(items, fn step ->
      steps = if leaves?(step), do: Map.get(onward, step.element.id, []), else: []
      later = Concurrent.behind(later, step.later)

      shifted =
        %{step | depth: step.depth + depth, later: later}
        |> Map.put(:map, map)
        |> among_maps(steps)

      one_of =
        if length(steps) > 1 and step.link.type == "requests",
          do: [%{one_of: Enum.map(steps, & &1.map), depth: shifted.depth + 1}],
          else: []

      [shifted | one_of] ++ Enum.flat_map(steps, &crossed_steps(&1, shifted.depth, later))
    end)
  end

  # A step that leaves the map through a contract.
  defp leaves?(%{crossing: _}), do: false
  defp leaves?(%{one_of: _}), do: false
  defp leaves?(%{gap: _}), do: false
  defp leaves?(step), do: step.link.type in ["requests", "publishes"]

  # Where a flow goes on in other maps, it does not end; where it does
  # not, no map provides the contract.
  defp among_maps(%{end: "no_provider"} = step, []), do: %{step | end: "no_provider_maps"}
  defp among_maps(%{end: _} = step, [_ | _]), do: %{step | end: nil, unread: false}
  defp among_maps(step, _steps), do: step

  defp crossed_steps(step, depth, later) do
    line = %{crossing: step, depth: depth + 1}

    case step.then do
      %{answer: _} = followed -> [line | flatten(followed, depth + 1, later)]
      _ -> [line]
    end
  end

  # The flow of `result` in the map of `q`, followed into the other maps, and
  # what leads to it there (`back`).
  defp followed(%{across: nil}, result), do: result

  defp followed(q, result) do
    case q.across.names[Path.expand(q.config)] do
      nil ->
        result

      name ->
        follow = fn pairs, leaves ->
          ways = %{pairs: pairs, leaves: leaves, ask: &ask_map(q, &1, &2)}
          Maps.follow(name, result.element.id, result, ways)
        end

        back = q.across.back |> follow.(&impact_entries/1) |> Impact.back()

        Map.merge(result, %{
          across: q.across.pairs |> follow.(&impact_leaves/1) |> Impact.across(),
          back: back,
          unread: q.across.unread
        })
    end
  end

  defp on_map(%{command: command} = query, plugins) when command in @estimates,
    do: evaluate(query, direct(plugins))

  defp on_map(query, plugins) do
    # In the shape of a command's result, so that a store that cannot be
    # used adds its warning as standard error.
    {0, outcome, warning} =
      SdmapCli.Store.answer(
        query.config,
        plugins,
        &{0, evaluate(query, stored(&1)), []},
        fn -> {0, evaluate(query, direct(plugins)), []} end
      )

    warned(outcome, warning)
  end

  defp warned({:ok, answer}, warning), do: {:ok, %{answer | err: [warning, answer.err]}}

  defp warned({:error, {:failed, err}, known}, warning),
    do: {:error, {:failed, [warning, err]}, known}

  defp warned(outcome, _warning), do: outcome

  # The answer of one map, rendered while its map is open.
  defp evaluate(query, source) do
    case source.(query.config, query.view) do
      {:ok, found} ->
        try do
          case outcome(query, found) do
            {:ok, q, results, total, note} ->
              {:ok,
               %{
                 out: map_answer(q, found, results, total),
                 err: [stale_warning(found.stale), note],
                 no_path: no_path?(q, results)
               }}

            {:error, reason} ->
              {:error, reason, known(query, found)}
          end
        after
          found.done.()
        end

      {:error, diagnostics} when is_list(diagnostics) ->
        if Enum.any?(diagnostics, &(&1.code in @not_built)),
          do: :skipped,
          else: {:error, {:failed, Enum.map(diagnostics, &[SdmapCli.format(&1), "\n"])}, []}

      {:error, message} ->
        {:error, {:failed, ["error: ", message, "\n"]}, []}
    end
  end

  defp map_answer(%{format: "json"} = q, found, results, total),
    do: json_doc(q, found.map, results, total, found.stale)

  defp map_answer(%{command: "complete"}, _found, [completion], _total), do: completion

  defp map_answer(q, found, results, total),
    do: render("text", q, found.map, results, total, false)

  # Which of the elements of path the map names (once or more), to tell
  # two maps apart.
  defp known(%{command: "path", arg: refs}, found),
    do:
      for(
        ref <- refs,
        do: not match?({:error, {:not_found, _}}, Query.resolve(found.whole.elements, ref))
      )

  defp known(_query, _found), do: []

  defp combine(query, outcomes) do
    skipped = for {name, :skipped} <- outcomes, do: name

    note =
      if skipped == [] or length(skipped) == length(outcomes),
        do: [],
        else: ["note: not built yet, skipped: ", Enum.join(skipped, ", "), "\n"]

    {code, out, err} =
      cond do
        length(skipped) == length(outcomes) ->
          {2, [],
           "error: no map is built yet; sdmap run MAP builds one (sdmap ls lists them) [no_map]\n"}

        query.command in @lists ->
          listed(query, outcomes)

        true ->
          picked(query, outcomes)
      end

    {code, out, [note, err]}
  end

  defp listed(query, outcomes) do
    answered = for {name, {:ok, a}} <- outcomes, do: {name, a}

    failed =
      for {name, {:error, reason, _known}} <- outcomes,
          do: prefixed(name, failure_text(query, reason))

    err = [Enum.map(answered, fn {name, a} -> prefixed(name, a.err) end), failed]

    cond do
      answered == [] -> {2, [], err}
      query.format == "json" -> {0, merged_json(Enum.map(answered, &elem(&1, 1).out)), err}
      query.command == "complete" -> {0, merged_completion(query, answered), err}
      true -> {0, Enum.map(answered, fn {name, a} -> grouped(name, a.out) end), err}
    end
  end

  defp picked(query, outcomes) do
    case Maps.pick(outcomes, from: Map.get(query, :from_map), to: Map.get(query, :to_map)) do
      {:ok, name, a} ->
        picked_answer(query, name, a)

      {:error, {:several, names}} ->
        {2, [],
         "error: #{text(ref(query))} names elements in several maps: " <>
           Enum.join(names, ", ") <> "; name one with --map [ambiguous_element]\n"}

      {:error, {:different_maps, from, to}} when query.across != nil ->
        across_path(query, from, to)

      {:error, {:different_maps, from, to}} ->
        [a, b] = query.arg

        {2, [],
         "error: #{text(a)} is in the map #{from} and #{text(b)} in the map #{to}; " <>
           "query path does not cross maps yet [different_maps]\n"}

      # Each map that fails says why, not only the first.
      {:error, {_name, _reason}} ->
        {2, [],
         for(
           {name, reason} <- failures(outcomes),
           do: prefixed(name, failure_text(query, reason))
         )}

      {:error, :not_found} ->
        {2, [],
         "error: no element #{text(unknown(query, outcomes))} in any map [unknown_element]\n"}
    end
  end

  defp failures(outcomes) do
    for {name, outcome} <- outcomes,
        reason = failure(outcome),
        do: {name, reason}
  end

  defp failure({:error, {:not_found, _}, _known}), do: nil
  defp failure({:error, {:not_found, _}}), do: nil
  defp failure({:error, reason, _known}), do: reason
  defp failure({:error, reason}), do: reason
  defp failure(_outcome), do: nil

  # A map without a path of its own may have one that leaves it and comes
  # back.
  defp picked_answer(query, name, %{no_path: true} = a) when query.across != nil do
    case across_path(query, name, name) do
      {0, _out, _err} = answer -> answer
      _ -> picked_answer(%{query | across: nil}, name, a)
    end
  end

  defp picked_answer(query, name, a) do
    out = if query.format == "json", do: encode(a.out), else: grouped(name, a.out)
    {0, out, a.err}
  end

  defp no_path?(%{command: "path"}, [%{paths: []}]), do: true
  defp no_path?(_query, _results), do: false

  # A path within one map that leaves it and comes back: the way through
  # the other maps (`across_path/3` from the map into itself), if the map
  # has none of its own. `nil` keeps the answer of the map.
  defp round_trip(%{command: "path", across: %{} = across} = q, results) do
    with true <- no_path?(q, results),
         name when name != nil <- across.names[Path.expand(q.config)],
         {0, _out, _err} = answer <- across_path(q, name, name) do
      answer
    else
      _ -> nil
    end
  end

  defp round_trip(_query, _results), do: nil

  # A path from an element of one map to one of another: the way through
  # the contracts that meet (`SdmapCore.Query.Maps.route/4`), then the path
  # within the last map.
  defp across_path(q, from_map, to_map) do
    [from_ref, to_ref] = q.arg
    paths = q.across.paths

    with {:ok, from, _found} <- resolved(q, from_map, from_ref),
         {:ok, to, found} <- resolved(q, to_map, to_ref),
         impact = %{
           q
           | command: "impact",
             limit: @max_limit,
             details: false,
             verbose: false,
             color: "never"
         },
         ways = %{
           pairs: q.across.pairs,
           leaves: fn map, id ->
             # A start that is itself a contract the flow leaves through,
             # such as a request, goes on where it is met.
             own = if {map, id} == {from_map, from.id}, do: own_leave(q, map, id), else: []

             case ask_map(impact, map, id) do
               {:ok, result} -> own ++ impact_leaves(result)
               {:error, _} -> own
             end
           end,
           arrive: &arrive(q, &1, to.id, paths[to_map], found)
         },
         {:ok, route} <- Maps.route({from_map, from.id}, to_map, ways) do
      # The path within each map that the flow crosses, from where it
      # enters to the contract it leaves through, as late as it left the one before.
      {hops, {entry, sent}} =
        Enum.map_reduce(route.crossings, {from.id, nil}, &hop(q, &1, &2))

      answer = q |> Map.put(:sent, sent) |> arrive(entry, to.id, paths[to_map], found)
      {0, across_path_out(q, hops, {to_map, found, answer || route.answer}), []}
    else
      {:error, :cut} ->
        {2, [],
         "error: no way from #{from_map} into #{to_map} within 16 maps (cut: more maps) [no_path]\n"}

      {:error, :no_way} ->
        {2, [],
         "error: no flow leads from #{text(from_ref)} in #{from_map} to #{text(to_ref)} in #{to_map} [no_path]\n"}

      {:error, reason} ->
        {2, [], error_text(q, reason)}
    end
  end

  defp hop(q, c, {entry, sent}) do
    config = q.across.paths[c.map]
    {:ok, found} = q.across.open.(c.map, config)
    segment = q |> Map.put(:sent, sent) |> arrive(entry, c.id, config, found)
    sent = if segment, do: Impact.left(segment.paths), else: sent || []
    {{c, found, segment && Map.put(segment, :mark, "← leaves the map")}, {c.step.id, sent}}
  end

  defp across_path_out(%{format: "json"} = q, hops, {to_map, found, answer}) do
    crossings =
      for {c, hop_found, segment} <- hops do
        hop_q = %{q | config: q.across.paths[c.map]}
        path = if segment, do: json_doc(hop_q, hop_found.map, [segment], 1, false)["results"]
        Map.put(crossing_json(c), "path", path)
      end

    %{q | config: q.across.paths[to_map]}
    |> json_doc(found.map, [answer], 1, false)
    |> Map.put("crossings", crossings)
    |> encode()
  end

  defp across_path_out(q, hops, {to_map, found, answer}) do
    for {c, hop_found, segment} <- hops do
      hop_q = %{q | config: q.across.paths[c.map]}
      within = if segment, do: render("text", hop_q, hop_found.map, [segment], 1, false), else: ""
      [grouped(c.map, within), crossing_line(c.step)]
    end ++
      [
        grouped(
          to_map,
          render("text", %{q | config: q.across.paths[to_map]}, found.map, [answer], 1, false)
        )
      ]
  end

  defp own_leave(q, map, id),
    do: if(Map.has_key?(q.across.pairs, {map, id}), do: [id], else: [])

  defp crossing_line(step) do
    note = if step.certain, do: "", else: " (possible)"
    "→ map #{step.map}: «#{text(step.technology)}» #{text(step.name)}#{note}\n"
  end

  defp resolved(q, map, ref) do
    with {:ok, found} <- q.across.open.(map, q.across.paths[map]),
         {:ok, element} <- Query.resolve(found.whole.elements, ref),
         do: {:ok, element, found}
  end

  # The path in the last map from where the flow arrives to the target,
  # if there is one.
  defp arrive(q, id, to, path, found) do
    case respond(%{q | arg: [id, to], config: path, across: nil}, found) do
      {:ok, [%{paths: [_ | _]} = result], 1, _note} -> result
      _ -> nil
    end
  end

  defp crossing_json(c) do
    s = c.step

    %{
      "map" => c.map,
      "contract" => c.id,
      "to" => %{
        "map" => s.map,
        "contract" => s.id,
        "name" => s.name,
        "technology" => s.technology
      },
      "certain" => s.certain,
      "basis" => s.basis
    }
  end

  defp ref(%{arg: [from, to]}), do: from <> " " <> to
  defp ref(%{arg: arg}), do: arg

  # Of the two elements of path, the first that no map knows.
  defp unknown(%{arg: [_, _] = refs}, outcomes) do
    known = for {_name, {:error, _reason, [_, _] = k}} <- outcomes, do: k

    refs
    |> Enum.with_index()
    |> Enum.find_value(hd(refs), fn {ref, i} ->
      if not Enum.any?(known, &Enum.at(&1, i)), do: ref
    end)
  end

  defp unknown(%{arg: ref}, _outcomes), do: ref

  defp failure_text(_query, {:failed, err}), do: err
  defp failure_text(query, reason), do: error_text(query, reason)

  # Each line of a map's error, after the map's name.
  defp prefixed(name, err) do
    for line <- err |> IO.iodata_to_binary() |> String.split("\n", trim: true),
        do: [name, ": ", line, "\n"]
  end

  # A map's text under a line with its name; nothing for a map without
  # results.
  defp grouped(name, text) do
    case text |> IO.iodata_to_binary() |> String.split("\n", trim: true) do
      [] -> []
      lines -> [name, "\n", Enum.map(lines, &["  ", &1, "\n"])]
    end
  end

  defp merged_json([doc | _] = docs) do
    %{
      doc
      | "maps" => Enum.flat_map(docs, & &1["maps"]),
        "results" => Enum.flat_map(docs, & &1["results"]),
        "total" => docs |> Enum.map(& &1["total"]) |> Enum.sum(),
        "truncated" => Enum.any?(docs, & &1["truncated"])
    }
    |> then(
      &if(Enum.any?(docs, fn d -> d["stale"] end),
        do: Map.put(&1, "stale", true),
        else: Map.delete(&1, "stale")
      )
    )
    |> encode()
  end

  # The references of all maps, each once and sorted, cut to the limit;
  # the prefix they all share is the one the prefixes of the maps share.
  defp merged_completion(query, answered) do
    completions = Enum.map(answered, fn {_name, a} -> a.out end)
    items = completions |> Enum.flat_map(& &1.items) |> Enum.sort() |> Enum.dedup()
    # Exact when one map at most has any, or each gave all it has; else a
    # reference two maps share may be counted twice, so the sum is a bound.
    sum = completions |> Enum.map(& &1.total) |> Enum.sum()
    complete = Enum.all?(completions, &(&1.total == length(&1.items)))
    exact = complete or Enum.count(completions, &(&1.total > 0)) <= 1
    total = if complete, do: length(items), else: sum

    common =
      case for(c <- completions, c.total > 0, do: c.common) do
        [] -> ""
        commons -> common_prefix(commons)
      end

    merged = %{
      items: Enum.take(items, query.limit),
      total: max(total, length(items)),
      common: common,
      bound: not exact
    }

    render("text", query, nil, [merged], 1, false)
  end

  defp common_prefix([first | rest]) do
    prefix =
      Enum.reduce(rest, first, &binary_part(&2, 0, :binary.longest_common_prefix([&1, &2])))

    valid_prefix(prefix)
  end

  # A prefix in bytes may end within a character.
  defp valid_prefix(prefix) do
    if String.valid?(prefix),
      do: prefix,
      else: valid_prefix(binary_part(prefix, 0, byte_size(prefix) - 1))
  end

  @doc "The warning for an answer from a stale map, or nothing."
  @spec stale_warning(boolean()) :: iodata()
  def stale_warning(false), do: []

  def stale_warning(true),
    do:
      "warning: the server answered from the map it loaded; the configuration or " <>
        "the snapshot changed since, and the new map is not loaded yet (run sdmap build " <>
        "with the name of the map if it is not built) [stale_map]\n"

  # A contract that meets contracts of other maps: `show` names them, and
  # `links` lists them after its own links, as `meets`, out where the flow
  # goes on and in where it comes from (`SdmapCore.Across.back/1`).
  defp respond(%{command: command, across: %{} = across} = q, found)
       when command in ["show", "links"] do
    with {:ok, start} <- Query.resolve(found.whole.elements, q.arg),
         name when name != nil <- across.names[Path.expand(q.config)] do
      meets = %{
        out: Map.get(across.pairs, {name, start.id}, []),
        in: Map.get(across.back, {name, start.id}, [])
      }

      met(respond(%{q | across: nil}, found), q, meets)
    else
      _ -> respond(%{q | across: nil}, found)
    end
  end

  # A chain that ends at a contract goes on in the maps that meet it: the
  # steps there follow, one level deeper, under a line that names the map.
  defp respond(%{command: "chain", across: %{}} = q, found) do
    all = %{q | across: nil, limit: :all}

    with {:ok, items, _all} <- respond(all, found),
         {:ok, start} <- Query.resolve(found.whole.elements, q.arg) do
      # What the analysis reports stands behind the steps, whatever the limit.
      {gaps, items} = Enum.split_with(items, &match?(%{gap: _}, &1))
      steps = followed_chain(%{q | limit: :all}, start, items)
      {:ok, Enum.take(steps, q.limit) ++ gaps, length(steps) + length(gaps)}
    end
  end

  # In a view with abstractions, the chain goes from contract to contract
  # through the whole map, since the methods that hold the control flow are
  # shadowed in the view.
  defp respond(%{command: "chain"} = q, %{view: %{abstractions: [_ | _]}} = found) do
    whole = found.whole
    opts = [depth: q.depth, limit: q.limit, abstract: whole.owner]

    with {:ok, start, page} <- Query.chain(whole.elements, whole.links, q.arg, opts),
         do: chained(q, start, page, found)
  end

  # Without them, it goes through the whole map too, so that what it reaches is what the
  # other questions say; the view only says what of it is shown.
  defp respond(%{command: "chain"} = q, %{whole: whole} = found) do
    chain = fn id, shown ->
      opts = [depth: q.depth, limit: q.limit, shown: shown]
      Query.chain(whole.elements, whole.links, id, opts)
    end

    with {:ok, %{id: id}} <- Query.resolve(found.elements, q.arg),
         {:ok, start, page} <- in_view(found, &chain.(id, &1)),
         do: chained(q, start, %{page | items: ended(page.items, whole)}, found)
  end

  # Impact and path read the whole map, in any view: the methods that hold
  # the control flow may be shadowed or left out of the view. The view
  # names the methods only.
  defp respond(%{command: "impact"} = q, found) do
    whole = found.whole

    opts = [limit: q.limit, sent: Map.get(q, :sent, false)]

    with {:ok, result} <- Query.impact(whole.elements, whole.links, q.arg, opts) do
      result =
        Map.merge(result, %{
          label: labeler(found),
          limit: q.limit,
          color: color?(q),
          details: q.details,
          verbose: q.verbose,
          lookup: lookup(found)
        })

      {:ok, [followed(q, result)], 1}
    end
  end

  # Cross-cutting behaviour comes from the whole map too: what intercepts
  # a place may be linked to a package or a component the view leaves out.
  defp respond(%{command: "aspects"} = q, found) do
    whole = found.whole

    with {:ok, result} <- Query.aspects(whole.elements, whole.links, q.arg, limit: q.limit) do
      {:ok, [result], 1}
    end
  end

  defp respond(%{command: "path", arg: [from, to]} = q, found) do
    whole = found.whole

    opts = [depth: q.depth, sent: Map.get(q, :sent)]

    with {:ok, result} <- Query.path(whole.elements, whole.links, from, to, opts) do
      result =
        Map.merge(result, %{
          label: labeler(found),
          limit: q.limit,
          depth: q.depth,
          verbose: q.verbose,
          color: color?(q)
        })

      {:ok, [result], 1, no_path_note(result, from, to)}
    end
  end

  defp respond(%{command: "views"}, found), do: {:ok, found.views, length(found.views)}

  # One result: the references, how many there are and their common
  # prefix (see SdmapCore.Query.complete/3).
  defp respond(%{command: "complete"} = q, found),
    do: {:ok, [Query.complete(found.elements, q.arg, q.limit)], 1}

  defp respond(%{command: "similar"} = q, found), do: similar(q, found)
  defp respond(%{command: "family"} = q, found), do: family(q, found)

  defp respond(%{command: "show"} = q, found) do
    with {:ok, [detail], 1} <- answer(q, found.elements, found.links) do
      notes = Query.gaps_around(found.whole.elements, found.whole.links, detail.element)
      {:ok, [Map.merge(detail, %{notes: notes, label: labeler(found)})], 1}
    end
  end

  defp respond(q, found), do: answer(q, found.elements, found.links)

  # What the analysis reports about the elements that a chain leads to follows
  # its steps. The whole map says it, a view may leave such an element out.
  # The text counts or lists them (see `ImpactOutput.gap_texts/3`), JSON has each.
  defp chained(q, start, page, %{whole: whole} = found) do
    elements = Query.gaps(whole.elements, whole.links, start)

    gaps =
      cond do
        q.format == "json" ->
          elements

        q.verbose ->
          for t <- ImpactOutput.gap_texts(elements, labeler(found), nil), do: "note: " <> t

        true ->
          ImpactOutput.gap_texts(elements, labeler(found), "--verbose")
      end

    gaps = for gap <- gaps, do: %{gap: gap, depth: 1}

    {:ok, page.items ++ gaps, page.total + length(gaps)}
  end

  # `fun` with what the view shows of an element.
  defp in_view(%{elements: %Index{} = index, view: view}, fun) do
    Index.cached(index, fn index ->
      fun.(&SdmapCli.View.shown(&1, view, fn id -> Index.member?(index, id) end))
    end)
  end

  defp in_view(%{elements: elements, view: view}, fun) do
    ids = MapSet.new(elements, & &1.id)
    fun.(&SdmapCli.View.shown(&1, view, fn id -> id in ids end))
  end

  # Each step with whether the flow ends at it as no code of the map receives what it sends,
  # as the chain of a view with abstractions has it. A view may leave out the code that does.
  defp ended(steps, whole) do
    sent = for s <- steps, leaves?(s), not s.seen, uniq: true, do: s.element
    none = Query.unserved(whole.elements, whole.links, sent)

    for s <- steps do
      ends? = leaves?(s) and not s.seen and is_map_key(none, s.element.id)
      unread? = ends? and none[s.element.id]
      Map.merge(s, %{end: if(ends?, do: "no_provider"), unread: unread?})
    end
  end

  # The contracts that the effects of an impact leave the map through.
  defp impact_leaves(result),
    do: for(e <- result.downstream, e.link.type in ["requests", "publishes"], do: e.element.id)

  # The contracts through which what triggers an impact comes into the map.
  defp impact_entries(result), do: for(t <- result.upstream.items, do: t.entry.id)

  defp answer(%{command: "find"} = q, elements, _links) do
    page = Query.find(elements, q.arg, q.types, q.limit)
    {:ok, page.items, page.total}
  end

  defp answer(%{command: "show"} = q, elements, links) do
    with {:ok, detail} <- Query.show(elements, links, q.arg), do: {:ok, [detail], 1}
  end

  defp answer(%{command: "links"} = q, elements, links) do
    opts = [direction: q.direction, types: q.types, depth: q.depth, limit: q.limit]

    with {:ok, _start, page} <- Query.links(elements, links, q.arg, opts),
         do: {:ok, page.items, page.total, no_links_note(page.total, q, elements, links)}
  end

  defp answer(%{command: "entries"} = q, elements, links) do
    page =
      Query.entries(elements, links, q.types, q.limit,
        technologies: q.technologies,
        exported: q.exported,
        all: Map.get(q, :code, false)
      )

    {:ok, page.items, page.total, fallback_note(page.fallback)}
  end

  # `--color auto` is resolved by the client (`with_color/2`), so that a
  # server, which has no terminal, paints only what the client asked.
  defp color?(q), do: q.color == "always"

  # Without links in the direction asked for (by default out of the element),
  # how many go the other way, so that nothing does not read as no links.
  defp no_links_note(0, %{direction: direction} = q, elements, links) when direction != :both do
    other = if direction == :out, do: :in, else: :out
    opts = [direction: other, types: q.types, limit: 1]

    case Query.links(elements, links, q.arg, opts) do
      {:ok, _start, %{total: 0}} ->
        "note: no links in or out [no_links]\n"

      {:ok, _start, page} ->
        "note: no links #{direction}; --direction #{other} has #{page.total} [no_links]\n"
    end
  end

  defp no_links_note(_total, _q, _elements, _links), do: []

  defp no_path_note(%{paths: [_ | _]}, _from, _to), do: []

  defp no_path_note(result, from, to) do
    reverse =
      if result.reverse,
        do: "; there is one the other way (sdmap query path #{quote_arg(to)} #{quote_arg(from)})",
        else: ""

    least = if result.least, do: least(result.least), else: ""

    "note: no path from #{text(from)} to #{text(to)} within --depth #{result.depth}#{least}#{reverse} [no_path]\n"
  end

  defp least(n) when n > @max_chain_depth,
    do: "; it takes at least #{n} links, more than --depth can be (#{@max_chain_depth})"

  defp least(n), do: "; it takes at least --depth #{n}"

  defp quote_arg(arg) do
    if String.match?(arg, ~r/^[A-Za-z0-9_.:#\/{}$<>;\[-]+$/),
      do: text(arg),
      else: "\"" <> text(arg) <> "\""
  end

  # The element of an id in the whole map, or nil.
  defp lookup(found) do
    case found.whole.elements do
      %Index{} = index ->
        &Index.element(index, &1)

      list ->
        by_id = Map.new(list, &{&1.id, &1})
        &Map.get(by_id, &1)
    end
  end

  # Names a method by its class and its name without parameters:
  # `OrderService.place`. A class whose name others of the map have too is
  # named with its package.
  defp labeler(found) do
    element = lookup(found)
    named = named(found)

    fn method ->
      class = method.parent && element.(method.parent)
      class = if class, do: class_name(class, named), else: "?"
      text(class <> "." <> (method.name |> String.split("(") |> hd()))
    end
  end

  # The elements of the whole map that have a name.
  defp named(found) do
    case found.whole.elements do
      %Index{} = index ->
        &Index.refs(index, :name, &1)

      list ->
        by_name = Enum.group_by(list, & &1.name)
        &Map.get(by_name, &1, [])
    end
  end

  # What a class is called among those of its name.
  defp class_name(class, named) do
    classes = for e <- named.(class.name), e.type in ["unit", "component"], do: e
    SdmapUml.Names.naming(classes, &SdmapUml.Names.of_class/1).(class)
  end

  # The structures that hold the same data as the element (see
  # SdmapCli.Similar.partners/4).
  defp similar(q, found) do
    with {:ok, element, by_id} <- structure(q, found) do
      all =
        SdmapCli.Similar.partners(
          element,
          by_id,
          found.whole.links,
          Map.get(found, :inferences, [])
        ) ++ similar_across(q, element, found.whole.links)

      {:ok, Enum.take(all, q.limit), length(all),
       [no_inferencers_note(found), per_map_note(q, found)]}
    end
  end

  @doc """
  The partners of `element` in the other maps of the user (see
  `SdmapCli.Similar.across/4`), with `links` those of its map and
  `across` as `crossing/3` gives it to a query of the map `config`; none
  without other maps.
  """
  @spec similar_across(map(), SdmapSdk.Element.t(), [SdmapSdk.Link.t()]) ::
          [SdmapCli.Similar.partner()]
  def similar_across(%{across: %{} = across, config: config}, element, links) do
    case across.names[Path.expand(config || "")] do
      nil ->
        []

      name ->
        meets = fn id ->
          Map.get(across.pairs, {name, id}, []) ++ Map.get(across.back, {name, id}, [])
        end

        SdmapCli.Similar.across(element, links, meets, &opened_lookups(across, &1))
    end
  end

  def similar_across(_query, _element, _links), do: []

  defp opened_lookups(across, map) do
    case across.open.(map, across.paths[map]) do
      {:ok, found} -> lookups(found.whole.elements, found.whole.links)
      _ -> :error
    end
  end

  # An element by id and the `carries` links of an element, in a map kept
  # as an index or as lists.
  defp lookups(%Index{} = index, _links) do
    carries = fn id -> for %{type: "carries"} = l <- Index.links(index, :out, id), do: l end
    {:ok, &Index.element(index, &1), carries}
  end

  defp lookups(elements, links) do
    by_id = Map.new(elements, &{&1.id, &1})
    carries = links |> Enum.filter(&(&1.type == "carries")) |> Enum.group_by(& &1.from)
    {:ok, &by_id[&1], &Map.get(carries, &1, [])}
  end

  # Estimates and families compare the structures of one map.
  defp per_map_note(%{across: %{}}, %{inferencers: [_ | _]}),
    do:
      "note: estimates and families compare the structures of this map only; " <>
        "structures of other maps are proven by contracts [estimates_per_map]\n"

  defp per_map_note(_q, _found), do: []

  # The families that hold the element, each with its structures in the
  # order of its elements.
  defp family(q, found) do
    with {:ok, element, by_id} <- structure(q, found) do
      all =
        for i <- SdmapCli.Similar.families(element, Map.get(found, :inferences, [])),
            do: %{inference: i, elements: Enum.map(i.elements, &by_id[&1])}

      {:ok, Enum.take(all, q.limit), length(all),
       [no_inferencers_note(found), per_map_note(q, found)]}
    end
  end

  defp structure(q, found) do
    elements = found.whole.elements

    with {:ok, element} <- Query.resolve(elements, q.arg),
         do: {:ok, element, Map.new(elements, &{&1.id, &1})}
  end

  defp no_inferencers_note(%{inferencers: [_ | _]}), do: []

  defp no_inferencers_note(_found),
    do:
      "note: the map has no estimates; list the similarity inferencer in the " <>
        ~s|configuration ("inferencers": [{"type": "similarity"}]) to estimate | <>
        "similar structures [no_inferencers]\n"

  # The note when entries fall back to the API of code (see
  # SdmapCore.Query.entries/5).
  defp fallback_note(false), do: []

  defp fallback_note(true),
    do:
      "note: the map exposes no endpoints, channels or triggers; listing its public API " <>
        "(Java, BEAM), as of a library (--technology selects contracts) [java_api]\n"

  ## JSON

  defp render("json", query, map, results, total, stale) do
    query |> json_doc(map, results, total, stale) |> encode()
  end

  defp render("text", query, _map, results, total, _stale) do
    lines = results |> Enum.map(&result_text(query.command, &1)) |> List.flatten()

    footer =
      if total > length(results),
        do: ["# #{total} results, showing #{length(results)}; raise --limit for more"],
        else: []

    Enum.map_join(columns(query.command, lines) ++ footer, "", &(&1 <> "\n"))
  end

  # The cells of a list are aligned in columns; the answers of impact and
  # path have their own layout, and those of complete are for the shell.
  defp columns(command, lines) when command in ["complete", "impact", "path"], do: lines
  defp columns(_command, lines), do: SdmapCli.Columns.align_tabbed(lines, @max_column)

  # The answer of one map. Each result names its map, by the name of its
  # project (see SdmapCli.Project), else, for a configuration given with
  # --config, by the name in the map.
  defp json_doc(query, map, results, total, stale) do
    name = SdmapCli.Project.name_of(query.config) || map["name"]

    %{
      "format" => @format,
      "maps" => [
        %{
          "name" => name,
          "title" => map["name"],
          "sources" =>
            for(s <- map["sources"], do: %{"id" => s["id"], "snapshot" => s["snapshot"]})
        }
      ],
      "query" => query_json(query),
      "results" => Enum.map(results, &Map.put(result_json(query.command, &1), "map", name)),
      "total" => total,
      "truncated" => total > length(results)
    }
    |> then(&if(stale, do: Map.put(&1, "stale", true), else: &1))
  end

  defp encode(doc), do: CanonicalJson.encode!(doc) <> "\n"

  defp query_json(q) do
    base =
      if q.command in ["views" | @estimates],
        do: %{"command" => q.command},
        else: %{"command" => q.command, "view" => q.view}

    Map.merge(base, query_extra(q))
  end

  defp depth_json(%{command: c}) when c in ["impact", "aspects"], do: %{}
  defp depth_json(q), do: %{"depth" => q.depth}

  defp query_extra(%{command: "complete"} = q), do: %{"word" => q.arg, "limit" => q.limit}

  defp query_extra(q) do
    case q.command do
      "find" ->
        %{"term" => q.arg, "types" => q.types, "limit" => q.limit}

      "show" ->
        %{"element" => q.arg}

      "entries" ->
        %{
          "types" => q.types,
          "technologies" => q.technologies,
          "exported" => q.exported,
          "limit" => q.limit
        }

      command when command in ["chain", "impact", "aspects"] ->
        Map.merge(%{"element" => q.arg, "limit" => q.limit}, depth_json(q))

      "path" ->
        %{"from" => hd(q.arg), "to" => List.last(q.arg), "limit" => q.limit, "depth" => q.depth}

      "views" ->
        %{}

      command when command in @estimates ->
        %{"element" => q.arg, "limit" => q.limit}

      "links" ->
        %{
          "element" => q.arg,
          "types" => q.types,
          "limit" => q.limit,
          "direction" => Atom.to_string(q.direction),
          "depth" => q.depth
        }
    end
  end

  defp result_json("find", e), do: Element.to_json(e)

  defp result_json("complete", c),
    do: %{"references" => c.items, "total" => c.total, "common" => c.common}

  defp result_json("show", d) do
    %{
      "element" => Element.to_json(d.element),
      "ancestors" => Enum.map(d.ancestors, &summary/1),
      "links" => %{"in" => d.links_in, "out" => d.links_out},
      "notes" => Enum.map(d.notes, &ImpactOutput.gap_json(&1)["notes"])
    }
    |> Map.merge(
      case d do
        %{across: m} ->
          %{
            "across" => %{
              "out" => Enum.map(m.out, &meets_json/1),
              "in" => Enum.map(m.in, &meets_json/1)
            }
          }

        _ ->
          %{}
      end
    )
  end

  defp result_json("links", %{meets: m, direction: direction}),
    do: %{"depth" => 1, "direction" => Atom.to_string(direction), "across" => meets_json(m)}

  defp result_json("links", hop) do
    %{
      "depth" => hop.depth,
      "direction" => Atom.to_string(hop.direction),
      "link" => Link.to_json(hop.link),
      "via" => hop.via.id,
      "element" => Element.to_json(hop.element)
    }
  end

  defp result_json("chain", %{one_of: maps, depth: depth}),
    do: %{"depth" => depth, "one_of" => maps}

  defp result_json("chain", %{crossing: step, depth: depth}) do
    %{
      "depth" => depth,
      "across" => %{
        "map" => step.map,
        "contract" => %{"id" => step.id, "name" => step.name, "technology" => step.technology},
        "certain" => step.certain,
        "basis" => step.basis,
        "then" =>
          case step.then do
            %{answer: _} -> "followed"
            :above -> "above"
            :cut -> "cut"
            {:error, _} -> "not_built"
          end
      }
    }
  end

  defp result_json("chain", %{gap: element, depth: depth}),
    do: Map.put(ImpactOutput.gap_json(element), "depth", depth)

  defp result_json("chain", step) do
    %{
      "depth" => step.depth,
      "link" => Link.to_json(step.link),
      "via" => step.via.id,
      "element" => Element.to_json(step.element),
      "seen" => step.seen,
      "cut" => step.cut,
      "ends" => step.ends,
      "dispatch" => step.dispatch,
      "condition" => condition_json(step.condition),
      "later" => ImpactOutput.later_json(step.later)
    }
    |> Map.merge(if Map.get(step, :repeated, false), do: %{"repeated" => true}, else: %{})
    |> Map.merge(if Map.get(step, :resumed, false), do: %{"resumed" => true}, else: %{})
    |> Map.merge(if Map.get(step, :hidden, false), do: %{"hidden" => true}, else: %{})
    |> Map.merge(through_json(Map.get(step, :through, [])))
    |> Map.merge(through_json(Map.get(step, :through, [])))
    |> Map.merge(if step.end, do: %{"end" => step.end}, else: %{})
    |> Map.merge(if step.unread, do: %{"unread" => true}, else: %{})
    |> Map.merge(abstract_json(step))
  end

  defp result_json("impact", r), do: ImpactOutput.impact_json(r, r.limit)
  defp result_json("path", r), do: ImpactOutput.path_json_result(r, r.limit)

  defp result_json("aspects", r) do
    %{
      "element" => summary(r.element),
      "interceptors" =>
        Enum.map(r.interceptors.items, fn i ->
          %{
            "place" => summary(i.place),
            "link" => Link.to_json(i.link),
            "code" => i.code && summary(i.code)
          }
        end),
      "interceptors_total" => r.interceptors.total,
      "places" => Enum.map(r.places.items, &summary/1),
      "places_total" => r.places.total
    }
  end

  defp result_json("views", view),
    do: %{"name" => view.name, "layers" => view.layers, "abstractions" => view.abstractions}

  defp result_json("entries", entry),
    do: %{
      "element" => Element.to_json(entry.element),
      "methods" => Enum.map(entry.methods, &summary/1)
    }

  defp result_json("similar", %{inference: nil, map: map, via: via} = s),
    do: %{
      "element" => Element.to_json(s.element),
      "estimate" => false,
      "proven" => s.proven,
      "possible" => SdmapCli.Similar.across_kind(via) == "possible",
      "other_map" => map,
      "via" => for(v <- via, do: Map.new(v, fn {k, x} -> {Atom.to_string(k), x} end)),
      "fields" => for({mine, theirs, _} <- s.pairs, do: [mine, theirs])
    }

  defp result_json("similar", %{inference: nil} = s),
    do: %{"element" => Element.to_json(s.element), "estimate" => false, "proven" => s.proven}

  defp result_json("similar", %{inference: i} = s) do
    %{
      "element" => Element.to_json(s.element),
      "estimate" => true,
      "inference" => i.id,
      "value" => i.value,
      "method" => i.method,
      "model" => i.model,
      "attributes" => i.attributes
    }
  end

  defp result_json("family", f) do
    i = f.inference

    %{
      "inference" => i.id,
      "value" => i.value,
      "method" => i.method,
      "model" => i.model,
      "elements" => Enum.map(f.elements, &Element.to_json/1),
      "attributes" => i.attributes
    }
  end

  # The fields of a step of the chain in a view with abstractions.
  defp through_json([]), do: %{}
  defp through_json(links), do: %{"through" => Enum.map(links, &Link.to_json/1)}

  defp abstract_json(%{shown: shown} = step) do
    %{
      "shown" => shown.id,
      "after" => step.after,
      "then" => step.then && step.then.id,
      "while" => Enum.map(step.while, &if(is_binary(&1), do: &1, else: &1.id)),
      "end" => step.end,
      "any_order" => step.any_order,
      "calls" => step.calls
    }
  end

  defp abstract_json(_step), do: %{}

  defp condition_json(:always), do: "always"
  defp condition_json(condition), do: condition

  @doc "An element in JSON: what tells it from others, and `known_from`."
  @spec summary(Element.t()) :: map()
  def summary(e) do
    Map.merge(
      %{"id" => e.id, "type" => e.type, "key" => e.key, "name" => e.name},
      Map.take(e.attributes, ["known_from"])
    )
  end

  ## Text

  defp result_text("find", e), do: element_line(e)

  # The references as they are, without escapes or cuts, so that a shell
  # can insert them; they hold no control characters. If they were cut, a
  # last line gives their number and, after a tab, their common prefix.
  defp result_text("complete", %{items: items, total: total} = c) do
    footer =
      if total > length(items),
        do: [
          "# #{if c[:bound], do: "up to ", else: ""}#{total} results, " <>
            "showing #{length(items)}; common prefix:\t" <> c.common
        ],
        else: []

    items ++ footer
  end

  defp result_text("show", d) do
    e = d.element

    [
      "id\t#{e.id}",
      "type\t#{e.type}",
      "key\t#{text(e.key)}",
      "name\t#{text(e.name)}",
      "source\t#{e.source}",
      "layers\t#{Enum.join(e.layers, ", ")}",
      "parents\t" <> Enum.map_join(d.ancestors, " > ", &"#{&1.type} #{text(&1.name)}")
    ] ++
      for(
        {k, v} <- Enum.sort(e.attributes),
        k != "diagnostics",
        do: "attribute\t#{text(k)} = #{text(CanonicalJson.encode!(v))}"
      ) ++
      for(
        gap <- Gaps.texts(e) ++ ImpactOutput.gap_texts(d.notes, d.label, nil),
        do: "note\t#{text(gap)}"
      ) ++
      ["links out\t" <> counts(d.links_out), "links in\t" <> counts(d.links_in)] ++
      across_lines(d)
  end

  defp result_text("links", %{meets: m, direction: direction}) do
    arrow = if direction == :out, do: "→", else: "←"
    note = if m.certain, do: [], else: ["(possible)"]

    Enum.join(
      [1, direction, "meets", "#{arrow} map #{text(m.map)}", meets_name(m), short(m.id) | note],
      "\t"
    )
  end

  defp result_text("links", hop) do
    Enum.join(
      [
        hop.depth,
        hop.direction,
        hop.link.type,
        element_line(hop.element),
        "via " <> short(hop.via.id)
        | runs_note(hop.link)
      ],
      "\t"
    )
  end

  # One line per step, indented by depth, so that the chain reads as a tree.
  defp result_text("chain", %{one_of: maps, depth: depth}),
    do:
      String.duplicate("  ", depth - 1) <>
        "→ one of: " <> Enum.map_join(maps, " | ", &"map #{text(&1)}")

  defp result_text("chain", %{crossing: step, depth: depth}) do
    note =
      case ImpactOutput.step_notes(step) do
        [] -> ""
        notes -> " (" <> Enum.join(notes, ", ") <> ")"
      end

    String.duplicate("  ", depth - 1) <>
      "→ map #{text(step.map)}: «#{text(step.technology)}» #{text(step.name)}#{note}"
  end

  defp result_text("chain", %{gap: text, depth: depth}),
    do: String.duplicate("  ", depth - 1) <> text

  defp result_text("chain", %{shown: _} = step) do
    line = [String.duplicate("  ", step.depth - 1) <> step.link.type, element_line(step.shown)]
    Enum.join(line ++ abstract_notes(step), "\t")
  end

  defp result_text("chain", step) do
    note =
      if(step.dispatch, do: ["(by dispatch)"], else: []) ++
        intercept_note(step.link) ++
        runs_note(step.link) ++
        later_notes(step) ++
        for(text <- List.wrap(SdmapReach.stored(step.link)), do: "(#{text})") ++
        for(text <- when_note(step), do: text(text)) ++
        if(step.hidden, do: ["(in hidden code)"], else: []) ++
        if(step.resumed, do: ["(goes on)"], else: []) ++
        List.wrap(end_text(step))

    Enum.join(
      [String.duplicate("  ", step.depth - 1) <> step.link.type, element_line(step.element)] ++
        note,
      "\t"
    )
  end

  defp result_text("impact", r), do: ImpactOutput.impact_text(r, r.label, r.limit, r.color)

  # What intercepts, one line per place and interceptor, from the outside
  # in; then where the element intercepts, one line each.
  defp result_text("aspects", r) do
    intercepted =
      for i <- r.interceptors.items do
        code = if i.code, do: element_line(i.code), else: short(i.link.from)

        Enum.join(
          ["intercepted", text(i.place.key), code] ++
            intercept_note(i.link) ++ settings(i.link) ++ objects(i.link) ++ steps(i),
          "\t"
        )
      end

    places = for p <- r.places.items, do: "intercepts\t" <> element_line(p)

    lines =
      intercepted ++
        more(r.interceptors, "interceptors") ++ places ++ more(r.places, "places")

    if lines == [], do: "no cross-cutting behaviour", else: Enum.join(lines, "\n")
  end

  defp result_text("path", r), do: ImpactOutput.path_text(r, r.label, r.limit, r.color)

  defp result_text("views", view) do
    Enum.join(
      [view.name, "layers " <> names(view.layers), "abstractions " <> names(view.abstractions)],
      "\t"
    )
  end

  defp result_text("entries", entry) do
    element_line(entry.element) <> "\t" <> Enum.map_join(entry.methods, ", ", &text(&1.key))
  end

  defp result_text("similar", %{inference: nil, map: map, via: via} = s),
    do:
      "#{SdmapCli.Similar.across_kind(via)}\tacross\tmap #{text(map)}\t" <>
        element_line(s.element) <>
        "\tvia " <> SdmapCli.Similar.via_text(via, &text/1) <> field_pairs(s)

  defp result_text("similar", %{inference: nil} = s),
    do: "proven\t#{s.proven}\t" <> element_line(s.element) <> field_pairs(s)

  defp result_text("similar", %{inference: i} = s),
    do:
      "#{SdmapCli.Similar.approx(i.value)}\t#{i.method}\t" <>
        element_line(s.element) <> field_pairs(s)

  # A family as a matrix: a line with its value, a line per structure, then
  # a line per meaning with the field of each structure (`-` for none), in
  # the order of the structures.
  defp result_text("family", f) do
    i = f.inference
    meanings = List.wrap(i.attributes["meanings"])

    [
      "#{SdmapCli.Similar.approx(i.value)}\t#{i.method}\tfamily of #{length(f.elements)}\t#{short(i.id)}"
    ] ++
      for(e <- f.elements, do: "  structure\t" <> element_line(e)) ++
      for m <- meanings do
        by_element = Enum.group_by(List.wrap(m["fields"]), & &1["element"], & &1["field"])
        cells = for e <- f.elements, do: meaning_cell(by_element[e.id])
        Enum.join(["  meaning", text(m["name"]) | cells], "\t")
      end
  end

  defp meaning_cell(nil), do: "-"
  defp meaning_cell(names), do: Enum.map_join(names, ", ", &text/1)

  # The field pairs, the asked element's field first.
  defp field_pairs(%{pairs: [_ | _] = pairs}),
    do:
      "\tfields " <>
        Enum.map_join(pairs, ", ", fn {mine, theirs, _} -> text("#{mine}=#{theirs}") end)

  defp field_pairs(_similar), do: ""

  # A method offering a contract is shown as its bean, and named; a use of
  # a contract says when and after what it happens, and how the chain ends.
  defp abstract_notes(step) do
    if SdmapSpec.Contract.concept(step.element.type) == nil,
      do: offer_notes(step),
      else: use_notes(step)
  end

  defp offer_notes(step) do
    method = if step.shown.id != step.element.id, do: ["(#{text(step.element.name)})"], else: []

    method ++
      runs_note(step.link) ++ later_notes(step) ++ List.wrap(end_text(step))
  end

  # When code takes a step, unless that is always, and once.
  defp when_note(%{condition: condition, repeated: repeated?}) do
    case condition do
      [_ | _] -> [Flow.text(condition)]
      _ when repeated? -> ["again and again"]
      _ -> []
    end
  end

  # When a step begins to run, if not with the one it is below.
  # In a view, hidden code on the way to it has no line of its own to say so.
  defp later_notes(%{link: link, later: later} = step) do
    for link <- Map.get(step, :through, []) ++ [link],
        only_if = Words.received(link),
        word <- Words.arrives(link),
        word in only_if or word in Words.later(later),
        uniq: true,
        do: "(#{text(word)})"
  end

  defp use_notes(step) do
    [
      condition_text(step.condition),
      if(step.parallel and "asynchronous" in step.later, do: "(asynchronous)"),
      SdmapReach.stored(step.link),
      if(step.after != [], do: "after " <> Enum.map_join(step.after, ", ", &text/1)),
      if(step.then, do: "then, after " <> text(step.then.name)),
      while_text(step.while),
      if(step.any_order, do: "(#{Words.any_order()})"),
      end_text(step)
    ]
    |> Enum.reject(&is_nil/1)
  end

  defp while_text([]), do: nil

  defp while_text(uses) do
    names = Enum.map_join(uses, ", ", &if(is_binary(&1), do: &1, else: text(&1.name)))
    "while #{names} #{if match?([_], uses), do: "runs", else: "run"}"
  end

  defp end_text(%{seen: true}), do: "(shown above)"
  defp end_text(%{end: "data"}), do: "(ends the chain)"
  defp end_text(%{ends: true}), do: "(ends the chain)"

  defp end_text(%{end: "no_provider"} = step),
    do: "(#{Words.unserved(step.link.type, step.unread)})"

  defp end_text(%{end: "no_provider_maps"} = step),
    do: "(#{Words.unserved(step.link.type, step.unread, "among the maps")})"

  defp end_text(%{cut: true}), do: "(#{Words.deeper()})"
  defp end_text(_step), do: nil

  defp condition_text(nil), do: "(condition unknown)"
  defp condition_text(condition), do: text(Flow.text(condition))

  defp counts(by_type) when by_type == %{}, do: "none"

  defp counts(by_type),
    do: by_type |> Enum.sort() |> Enum.map_join(", ", fn {type, n} -> "#{type} #{n}" end)

  defp names([]), do: "none"
  defp names(names), do: Enum.join(names, ", ")

  defp element_line(e) do
    name = SdmapSpec.Contract.shown_name(e)
    Enum.join([e.type, text(e.key), text(name), short(e.id)], "\t")
  end

  # How an intercepts link runs: its stage and phase, and whether nothing tells its order.
  defp intercept_note(%Link{type: "intercepts", attributes: a} = link) do
    phase = a["phase"] || "around"
    only = if SdmapSdk.Aspect.Index.on_failure?(link), do: ", only on failure", else: ""

    on =
      case a["proceeds"] do
        "never" -> ", never proceeds"
        "possible" -> ", may not proceed"
        nil -> ""
      end

    among = if among = Aspects.among(link), do: ", " <> Aspects.among_text(among), else: ""

    ["(#{SdmapSdk.Aspect.Index.stage(link)}, #{phase}#{only}#{on}#{among})"]
  end

  defp intercept_note(_link), do: []

  # Whether a step runs behind the code that intercepts it; `intercept_note/1`
  # says what only the link itself leaves open.
  defp runs_note(link) do
    case Aspects.runs(link) do
      :never -> ["(never runs)"]
      :possible -> if only_on_failure?(link), do: [], else: ["(possible)"]
      _ -> []
    end
  end

  defp only_on_failure?(%Link{type: "intercepts"} = link),
    do: SdmapSdk.Aspect.Index.on_failure?(link) and not SdmapReach.unsure?(link)

  defp only_on_failure?(_link), do: false

  # The mechanism, events, binding, pattern and order of an intercepts link.
  defp settings(%Link{attributes: a} = link) do
    events = if a["event"], do: link |> SdmapSdk.Aspect.events() |> Enum.join(", ")

    for {k, v} <- [
          {"mechanism", a["mechanism"]},
          {"event", events},
          {"binding", a["binding"]},
          {"pattern", a["pattern"]},
          {"order", a["order"]}
        ],
        v != nil,
        do: "#{k} #{text(to_string(v))}"
  end

  defp objects(link),
    do: for(objects <- List.wrap(SdmapUml.Aspects.objects(link.attributes)), do: text(objects))

  # The lines of the steps that a link stands for, if not for the method.
  defp steps(%{link: %{attributes: %{"scope" => %{"execution" => true}}}}), do: []

  defp steps(%{link: %{attributes: %{"scope" => %{"nodes" => at}}}, place: place}) do
    nodes = List.to_tuple(place.attributes["control_flow"]["nodes"] || [])

    lines =
      for i <- at, i < tuple_size(nodes), line = elem(nodes, i)["line"], uniq: true, do: line

    if lines == [], do: ["within the method"], else: ["at line " <> Enum.join(lines, ", ")]
  end

  defp steps(_interceptor), do: []

  defp more(%{items: items, total: total}, what) when total > length(items),
    do: ["… #{total - length(items)} more #{what}"]

  defp more(_page, _what), do: []

  defp short(id), do: binary_part(id, 0, 12)

  @doc """
  Text from the map, safe to print on one line: control characters
  (C0, DEL, C1) and the Unicode line and paragraph separators become
  `\\u{…}` escapes, and text longer than #{@max_text} characters is cut
  with `…`.
  """
  @spec text(String.t()) :: String.t()
  def text(value) do
    cut =
      if String.length(value) > @max_text,
        do: String.slice(value, 0, @max_text) <> "…",
        else: value

    for <<c::utf8 <- cut>>, into: "" do
      if c < 0x20 or c in 0x7F..0x9F or c in [0x2028, 0x2029],
        do: "\\u{" <> Integer.to_string(c, 16) <> "}",
        else: <<c::utf8>>
    end
  end

  defp met({:ok, [detail], 1}, %{command: "show"}, meets),
    do: {:ok, [Map.put(detail, :across, meets)], 1}

  defp met({:ok, items, total, note}, %{command: "links"} = q, meets) do
    extra =
      for direction <- [:out, :in],
          q.direction in [direction, :both],
          m <- meets[direction],
          do: %{meets: m, direction: direction}

    note = if extra == [], do: note, else: []
    shown = Enum.take(extra, max(q.limit - length(items), 0))
    {:ok, items ++ shown, total + length(extra), note}
  end

  defp met(other, _q, _meets), do: other

  defp meets_json(m) do
    %{
      "map" => m.map,
      "contract" => %{"id" => m.id, "name" => m.name, "technology" => m.technology},
      "certain" => m.certain,
      "basis" => m.basis
    }
  end

  defp meets_name(m), do: "«#{text(m.technology)}» #{text(m.name)}"

  defp meets_line(arrow, m),
    do:
      "#{arrow} map #{text(m.map)}: #{meets_name(m)} #{short(m.id)}" <>
        if(m.certain, do: "", else: " (possible)")

  defp across_lines(%{across: m}),
    do:
      for(o <- m.out, do: "across out\t" <> meets_line("→", o)) ++
        for(i <- m.in, do: "across in\t" <> meets_line("←", i))

  defp across_lines(_detail), do: []
end

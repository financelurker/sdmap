# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmCli.Query do
  @moduledoc """
  `sdm query`: answers small questions about the built map (see
  `SdmCore.Query`) without building it.

      sdm query find TERM [--type T]... [--limit N]
      sdm query show ELEMENT
      sdm query links ELEMENT [--direction in|out|both] [--type LINK]... [--depth N] [--limit N]
      sdm query entries [--type T]... [--limit N]
      sdm query chain ELEMENT [--depth N] [--limit N]

  and for all of them `[--format text|json] [--max-visibility LEVEL]
  [--config FILE]`.

  The map comes only from the map cache, which `sdm build` and `sdm run`
  fill; without it, the query fails at once with `no_map` (exit code 2)
  instead of analyzing, which can take minutes. The map is filtered to
  `--max-visibility`, by default the least restrictive configured level,
  as for `sdm diagram sequence`.

  `text` (the default) prints one line per element, with tab-separated
  columns, and a last line starting with `#` if the list was cut. Text
  from the map comes from the analyzed code: control characters in it are
  written as `\\u{…}` escapes and long values are cut, so that it cannot
  change the terminal or the line format. `json` prints one canonical JSON
  document, `{"format": "sdm-query/1", "map", "sources", "query",
  "results", "total", "truncated"}`, with elements in the form of the map
  schema.
  """

  alias SdmCore.Query
  alias SdmSdk.{Element, Link}
  alias SdmSpec.CanonicalJson

  @format "sdm-query/1"
  @commands ~w(find show links entries chain)
  @max_limit 1000
  @max_depth 5
  @max_chain_depth 20
  @chain_depth 8
  @max_text 200

  @doc "The subcommands of `sdm query`, in the order of the usage text."
  @spec commands() :: [String.t()]
  def commands, do: @commands

  @doc "The options of `sdm query`."
  @spec options() :: keyword()
  def options,
    do: [
      config: :string,
      format: :string,
      limit: :integer,
      type: [:string, :keep],
      max_visibility: :string,
      direction: :string,
      depth: :integer
    ]

  @doc """
  Checks the parsed arguments of `sdm query`: the subcommand, its one
  argument (if it takes one) and the options it allows. Returns the query.
  """
  @spec check(keyword(), [String.t()]) :: {:ok, map()} | {:error, String.t()}
  def check(opts, args) do
    with {:ok, command, arg} <- command(args),
         :ok <- allowed(command, opts),
         {:ok, format} <- one_of(Keyword.get(opts, :format, "text"), ~w(text json), "--format"),
         {:ok, direction} <-
           one_of(Keyword.get(opts, :direction, "out"), ~w(in out both), "--direction"),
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
         max_visibility: opts[:max_visibility],
         config: Keyword.get(opts, :config, "sdm.json")
       }}
    end
  end

  defp max_depth("chain"), do: @max_chain_depth
  defp max_depth(_command), do: @max_depth

  defp default_depth("chain"), do: @chain_depth
  defp default_depth(_command), do: 1

  defp command([c, arg]) when c in ["find", "show", "links", "chain"], do: {:ok, c, arg}
  defp command(["entries"]), do: {:ok, "entries", nil}

  defp command([c | _]) when c in ["find", "show", "links", "chain"],
    do: {:error, "query #{c} needs exactly one #{if c == "find", do: "TERM", else: "ELEMENT"}"}

  defp command(["entries" | _]), do: {:error, "query entries takes no arguments"}
  defp command(_), do: {:error, "query needs one of: #{Enum.join(@commands, ", ")}"}

  @only %{
    "show" => [:limit, :type, :direction, :depth],
    "find" => [:direction, :depth],
    "entries" => [:direction, :depth],
    "links" => [],
    "chain" => [:type, :direction]
  }

  defp allowed(command, opts) do
    case Enum.find(@only[command], &Keyword.has_key?(opts, &1)) do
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

  @doc """
  Runs a checked query on the map of the configuration, from the cache.
  Writes the answer to standard output and problems to standard error;
  returns the exit code.
  """
  @spec run(map(), [module()], (SdmSdk.Diagnostic.t() -> :ok)) :: non_neg_integer()
  def run(query, plugins, print) do
    with {:ok, config, built} <- SdmCore.build_map(query.config, plugins, cache: :only),
         {:ok, max} <- max_visibility(query.max_visibility, config.levels),
         {elements, links} = SdmCore.Build.filter(built.elements, built.links, config.levels, max),
         {:ok, results, total} <- answer(query, elements, links) do
      query = Map.put(query, :max_visibility, max)
      IO.write(render(query.format, query, built.map, results, total))
      0
    else
      {:error, diagnostics} when is_list(diagnostics) ->
        Enum.each(diagnostics, print)
        2

      {:error, message} when is_binary(message) ->
        IO.puts(:stderr, "error: " <> message)
        2

      {:error, {:not_found, ref}} ->
        IO.puts(
          :stderr,
          "error: no element #{text(ref)} in the map (within the visibility shown) [unknown_element]"
        )

        2

      {:error, {:ambiguous, ref, candidates}} ->
        IO.puts(
          :stderr,
          "error: #{text(ref)} names several elements; use TYPE:KEY or an id [ambiguous_element]\n" <>
            Enum.map_join(candidates, "\n", &("  " <> element_line(&1)))
        )

        2
    end
  end

  defp max_visibility(nil, levels), do: {:ok, hd(levels)}

  defp max_visibility(level, levels) do
    if level in levels,
      do: {:ok, level},
      else: {:error, "--max-visibility must be one of #{Enum.join(levels, ", ")}"}
  end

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
         do: {:ok, page.items, page.total}
  end

  defp answer(%{command: "entries"} = q, elements, links) do
    page = Query.entries(elements, links, q.types, q.limit)
    {:ok, page.items, page.total}
  end

  defp answer(%{command: "chain"} = q, elements, links) do
    with {:ok, _start, page} <-
           Query.chain(elements, links, q.arg, depth: q.depth, limit: q.limit),
         do: {:ok, page.items, page.total}
  end

  ## JSON

  defp render("json", query, map, results, total) do
    CanonicalJson.encode!(%{
      "format" => @format,
      "map" => map["name"],
      "sources" => for(s <- map["sources"], do: %{"id" => s["id"], "snapshot" => s["snapshot"]}),
      "query" => query_json(query),
      "results" => Enum.map(results, &result_json(query.command, &1)),
      "total" => total,
      "truncated" => total > length(results)
    }) <> "\n"
  end

  defp render("text", query, _map, results, total) do
    lines = Enum.map(results, &result_text(query.command, &1))

    footer =
      if total > length(results),
        do: ["# #{total} results, showing #{length(results)}; raise --limit for more"],
        else: []

    Enum.map_join(List.flatten(lines) ++ footer, "", &(&1 <> "\n"))
  end

  defp query_json(q) do
    base = %{"command" => q.command, "max_visibility" => q.max_visibility}

    extra =
      case q.command do
        "find" ->
          %{"term" => q.arg, "types" => q.types, "limit" => q.limit}

        "show" ->
          %{"element" => q.arg}

        "entries" ->
          %{"types" => q.types, "limit" => q.limit}

        "chain" ->
          %{"element" => q.arg, "limit" => q.limit, "depth" => q.depth}

        "links" ->
          %{
            "element" => q.arg,
            "types" => q.types,
            "limit" => q.limit,
            "direction" => Atom.to_string(q.direction),
            "depth" => q.depth
          }
      end

    Map.merge(base, extra)
  end

  defp result_json("find", e), do: Element.to_json(e)

  defp result_json("show", d) do
    %{
      "element" => Element.to_json(d.element),
      "ancestors" => Enum.map(d.ancestors, &summary/1),
      "links" => %{"in" => d.links_in, "out" => d.links_out}
    }
  end

  defp result_json("links", hop) do
    %{
      "depth" => hop.depth,
      "direction" => Atom.to_string(hop.direction),
      "link" => Link.to_json(hop.link),
      "via" => hop.via.id,
      "element" => Element.to_json(hop.element)
    }
  end

  defp result_json("chain", step) do
    %{
      "depth" => step.depth,
      "link" => Link.to_json(step.link),
      "via" => step.via.id,
      "element" => Element.to_json(step.element),
      "seen" => step.seen,
      "ends" => step.ends,
      "dispatch" => step.dispatch
    }
  end

  defp result_json("entries", entry),
    do: %{
      "element" => Element.to_json(entry.element),
      "methods" => Enum.map(entry.methods, &summary/1)
    }

  defp summary(e), do: %{"id" => e.id, "type" => e.type, "key" => e.key, "name" => e.name}

  ## Text

  defp result_text("find", e), do: element_line(e)

  defp result_text("show", d) do
    e = d.element

    [
      "id\t#{e.id}",
      "type\t#{e.type}",
      "key\t#{text(e.key)}",
      "name\t#{text(e.name)}",
      "source\t#{e.source}",
      "visibility\t#{e.visibility}",
      "layers\t#{Enum.join(e.layers, ", ")}",
      "parents\t" <> Enum.map_join(d.ancestors, " > ", &"#{&1.type} #{text(&1.name)}")
    ] ++
      for(
        {k, v} <- Enum.sort(e.attributes),
        do: "attribute\t#{text(k)} = #{text(CanonicalJson.encode!(v))}"
      ) ++
      ["links out\t" <> counts(d.links_out), "links in\t" <> counts(d.links_in)]
  end

  defp result_text("links", hop) do
    Enum.join(
      [
        hop.depth,
        hop.direction,
        hop.link.type,
        element_line(hop.element),
        "via " <> short(hop.via.id)
      ],
      "\t"
    )
  end

  # One line per step, indented by depth, so that the chain reads as a tree.
  defp result_text("chain", step) do
    note =
      if(step.dispatch, do: ["(by dispatch)"], else: []) ++
        cond do
          step.seen -> ["(shown above)"]
          step.ends -> ["(ends the chain)"]
          true -> []
        end

    Enum.join(
      [String.duplicate("  ", step.depth - 1) <> step.link.type, element_line(step.element)] ++
        note,
      "\t"
    )
  end

  defp result_text("entries", entry) do
    element_line(entry.element) <> "\t" <> Enum.map_join(entry.methods, ", ", &text(&1.key))
  end

  defp counts(by_type) when by_type == %{}, do: "none"

  defp counts(by_type),
    do: by_type |> Enum.sort() |> Enum.map_join(", ", fn {type, n} -> "#{type} #{n}" end)

  defp element_line(e), do: Enum.join([e.type, text(e.key), text(e.name), short(e.id)], "\t")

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
end

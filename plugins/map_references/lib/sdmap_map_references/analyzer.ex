# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapMapReferences.Analyzer do
  @moduledoc """
  Analyzer `sdmap`: connects the maps that `sdmap` sources deliver to
  the `library` elements of this map, as the specification's "References
  between maps" defines it.

  For each `sdmap` source, in the order of their ids:

    1. The map document is read and validated against the map schema. A
       document that is too large, not JSON or not a valid map is reported
       as a warning, and the source is not used.
    2. Each `artifact` element of the document is matched to the `library`
       elements of this map with the same `purl` and `sha256`. A document
       that matches no library is reported with the coordinates and digests
       on both sides, and is not used.
    3. Each matched library gets the attribute `map`: the referenced map's
       `name`, `spec_version`, `purl` and `sha256`, the option `include`,
       and the `path` as configured. A library that an earlier source
       already matched keeps that reference; the later one is reported.
    4. With `include` `bundle`, the elements below the matched artifact are
       bundled below the library: with the source's id, the attribute
       `origin` (`map` and `id` in the referenced map, replacing an
       `origin` they had there). Links between bundled elements are bundled
       too. An artifact is bundled only once, below the first library it
       matches.

  The analyzer requires `jar`, which finds the libraries, and has no
  options.
  """

  @behaviour SdmapSdk.Analyzer

  alias SdmapSdk.Analyzer.Contribution
  alias SdmapSdk.{Diagnostic, Element, Enrichment, Link}

  @impl true
  def type, do: "sdmap"

  @impl true
  def sdk_version, do: "0.1.0"

  @impl true
  def requires, do: ["jar"]

  @impl true
  def provides,
    do: [
      "calls",
      "unit",
      "copies",
      "exposes:java",
      "implements",
      "library.containers",
      "library.map",
      "function",
      "operation:java",
      "overrides",
      "namespace",
      "references"
    ]

  @impl true
  def reads, do: ["library"]

  @doc "Applies if the snapshot has a source of type `sdmap`."
  @impl true
  def applies?(input), do: Enum.any?(input.sources, &(&1.type == "sdmap"))

  @impl true
  def validate_options(options) do
    case Enum.sort(Map.keys(options)) do
      [] -> :ok
      keys -> {:error, for(k <- keys, do: {"/" <> k, "is not an option of the sdmap analyzer"})}
    end
  end

  @impl true
  def analyze(input) do
    by_purl =
      input.elements
      |> Enum.filter(&(&1.type == "library" and is_binary(&1.attributes["purl"])))
      |> Enum.sort_by(& &1.id)
      |> Enum.group_by(& &1.attributes["purl"])

    initial = %{claimed: %{}, elements: [], links: [], enrichments: [], diagnostics: []}

    acc =
      input.sources
      |> Enum.filter(&(&1.type == "sdmap"))
      |> Enum.sort_by(& &1.id)
      |> Enum.reduce(initial, fn source, acc ->
        case load(source, input.read) do
          {:ok, ref} -> connect(ref, by_purl, acc)
          {:error, d} -> %{acc | diagnostics: [d | acc.diagnostics]}
        end
      end)

    {:ok,
     %Contribution{
       elements: acc.elements |> List.flatten(),
       links: acc.links |> List.flatten(),
       enrichments: Enum.reverse(acc.enrichments),
       diagnostics: Enum.reverse(acc.diagnostics)
     }}
  end

  ## Loading

  defp load(source, read) do
    loc = %{"source" => source.id}
    items = Map.new(source.items, &{&1.key, &1})
    max = SdmapMapReferences.max_size()

    with {:ok, map_item} <- fetch_item(items, "map", loc),
         {:ok, ref_item} <- fetch_item(items, "reference", loc),
         :ok <-
           if(map_item.size <= max,
             do: :ok,
             else: {:error, warn(:too_large, "the map is larger than #{max} bytes", loc)}
           ),
         {:ok, options} <- read_reference(read, source.id, ref_item.key, loc),
         {:ok, doc} <- read_map(read, source.id, map_item.key, loc) do
      {:ok, Map.merge(options, %{source: source.id, doc: doc, loc: loc})}
    end
  end

  defp fetch_item(items, key, loc) do
    case Map.fetch(items, key) do
      {:ok, item} ->
        {:ok, item}

      :error ->
        {:error,
         warn(:missing_item, "the snapshot of the source has no item #{key}; run acquire", loc)}
    end
  end

  defp read_reference(read, source, key, loc) do
    with {:ok, bytes} <- read.(source, key),
         {:ok, %{"include" => include, "path" => path}}
         when include in ["reference", "bundle"] and is_binary(path) <- JSON.decode(bytes) do
      {:ok, %{include: include, path: path}}
    else
      {:error, %Diagnostic{} = d} -> {:error, %{d | severity: :warning}}
      _ -> {:error, warn(:invalid_reference, "the item reference is not valid; run acquire", loc)}
    end
  end

  defp read_map(read, source, key, loc) do
    with {:ok, bytes} <- read.(source, key),
         {:ok, doc} <- decode(bytes, loc),
         :ok <- validate(doc, loc) do
      {:ok, doc}
    else
      {:error, %Diagnostic{} = d} -> {:error, %{d | severity: :warning}}
    end
  end

  defp decode(bytes, loc) do
    case JSON.decode(bytes) do
      {:ok, doc} -> {:ok, doc}
      {:error, _} -> {:error, warn(:invalid_map, "the map is not valid JSON", loc)}
    end
  end

  # Error messages name JSON Pointers and rules, never values of the
  # document.
  defp validate(doc, loc) do
    case SdmapSpec.validate(:map, doc) do
      :ok ->
        :ok

      {:error, errors} ->
        shown =
          errors
          |> Enum.take(3)
          |> Enum.map_join("; ", fn {pointer, message} -> "#{pointer} #{message}" end)

        {:error,
         warn(
           :invalid_map,
           "the map does not follow the specification (#{length(errors)} errors: #{shown})",
           loc
         )}
    end
  end

  ## Matching

  defp connect(ref, by_purl, acc) do
    artifacts =
      for %{"type" => "artifact", "attributes" => %{"purl" => purl, "sha256" => sha}} = a <-
            ref.doc["elements"],
          is_binary(purl) and is_binary(sha),
          do: a

    matches =
      for a <- artifacts,
          lib <- Map.get(by_purl, a["attributes"]["purl"], []),
          lib.attributes["sha256"] == a["attributes"]["sha256"],
          do: {lib, a}

    if matches == [] do
      %{acc | diagnostics: [no_match(ref, artifacts, by_purl) | acc.diagnostics]}
    else
      {acc, _bundled} =
        matches
        |> Enum.sort_by(fn {lib, a} -> {lib.id, a["id"]} end)
        |> Enum.reduce({acc, MapSet.new()}, &claim(&1, ref, &2))

      acc
    end
  end

  defp claim({lib, artifact}, ref, {acc, bundled}) do
    case Map.fetch(acc.claimed, lib.id) do
      {:ok, other} ->
        d =
          warn(
            :library_already_referenced,
            "the library #{lib.key} already refers to the map of source #{other}",
            ref.loc
          )

        {%{acc | diagnostics: [d | acc.diagnostics]}, bundled}

      :error ->
        attrs = artifact["attributes"]

        reference = %{
          "name" => ref.doc["name"],
          "spec_version" => ref.doc["spec_version"],
          "purl" => attrs["purl"],
          "sha256" => attrs["sha256"],
          "include" => ref.include,
          "path" => ref.path
        }

        acc = %{
          acc
          | claimed: Map.put(acc.claimed, lib.id, ref.source),
            enrichments: [
              Enrichment.new(lib.id, attributes: %{"map" => reference}) | acc.enrichments
            ]
        }

        if ref.include == "bundle" and not MapSet.member?(bundled, artifact["id"]) do
          {bundle(lib, artifact, ref, acc), MapSet.put(bundled, artifact["id"])}
        else
          {acc, bundled}
        end
    end
  end

  defp no_match(ref, artifacts, by_purl) do
    sides =
      artifacts
      |> Enum.map(fn a ->
        purl = a["attributes"]["purl"]
        here = Map.get(by_purl, purl, [])

        found =
          if here == [],
            do: "no library has this purl",
            else:
              "libraries here have sha256 " <>
                Enum.map_join(here, ", ", & &1.attributes["sha256"])

        "#{purl} with sha256 #{a["attributes"]["sha256"]} (#{found})"
      end)
      |> Enum.sort()

    message =
      case sides do
        [] ->
          "the map #{ref.doc["name"]} has no artifact with purl and sha256, so it matches no library"

        _ ->
          "the map #{ref.doc["name"]} matches no library: " <> Enum.join(sides, "; ")
      end

    warn(:no_matching_library, message, ref.loc)
  end

  ## Bundling

  defp bundle(lib, artifact, ref, acc) do
    elements = ref.doc["elements"]
    children = Enum.group_by(elements, & &1["parent"])
    below = descendants(children, [artifact["id"]], []) |> Enum.sort_by(& &1["id"])

    ids = Map.new(below, &{&1["id"], SdmapSpec.Id.element_id(&1["type"], ref.source, &1["key"])})

    if ids |> Map.values() |> Enum.uniq() |> length() != length(below) do
      d =
        warn(
          :not_bundled,
          "the map #{ref.doc["name"]} has elements of the same type and key from several sources below its artifact, so it is only referenced",
          ref.loc
        )

      %{acc | diagnostics: [d | acc.diagnostics]}
    else
      new_elements = for e <- below, do: bundled(e, ids, lib.id, artifact["id"], ref)

      new_links =
        for l <- ref.doc["links"],
            Map.has_key?(ids, l["from"]) and Map.has_key?(ids, l["to"]),
            do: Link.new(l["type"], ids[l["from"]], ids[l["to"]], l["attributes"])

      containers =
        for %{} = containers <- [artifact["attributes"]["containers"]],
            do: Enrichment.new(lib.id, attributes: %{"containers" => containers})

      %{
        acc
        | elements: [new_elements | acc.elements],
          links: [new_links | acc.links],
          enrichments: containers ++ acc.enrichments
      }
    end
  end

  defp bundled(e, ids, library, artifact, ref) do
    parent = if e["parent"] == artifact, do: library, else: Map.fetch!(ids, e["parent"])

    %Element{
      id: Map.fetch!(ids, e["id"]),
      type: e["type"],
      key: e["key"],
      name: e["name"],
      source: ref.source,
      parent: parent,
      layers: e["layers"],
      attributes: Map.put(e["attributes"], "origin", %{"map" => ref.doc["name"], "id" => e["id"]})
    }
  end

  defp descendants(_children, [], acc), do: acc

  defp descendants(children, [id | rest], acc) do
    kids = Map.get(children, id, [])
    descendants(children, Enum.map(kids, & &1["id"]) ++ rest, kids ++ acc)
  end

  defp warn(code, message, loc), do: Diagnostic.warning(code, message, loc)
end

# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapWebmap.OpeningsTest do
  @moduledoc """
  Random applications of beans and classes that are no beans, with methods
  of every visibility that call each other and read tables: wherever a
  node of an activity shows an effect further in, it opens an activity
  that the page can load.
  """

  use ExUnit.Case, async: true
  use ExUnitProperties

  alias SdmapSdk.{Element, Link}

  @accesses [["public"], ["protected"], ["private"], [], ["public", "static"]]

  # A class: whether a bean represents it, and its methods, each with its
  # access, the methods it calls (by index into all methods) and whether it
  # reads a table.
  defp app do
    method = tuple({member_of(@accesses), list_of(integer(0..11), max_length: 3), boolean()})

    list_of(tuple({boolean(), list_of(method, min_length: 1, max_length: 3)}),
      min_length: 2,
      max_length: 4
    )
  end

  defp input(classes) do
    artifact = Element.new("artifact", "s", "artifact", name: "app 1.0")
    pkg = Element.new("namespace", "s", "com.x", parent: artifact.id, layers: ["java"])

    table =
      Element.new("dataset", "s", "sql - t",
        name: "t",
        parent: artifact.id,
        attributes: %{"contract" => SdmapSpec.Contract.attribute("data", "sql", nil, "t")}
      )

    shaped =
      for {{bean?, methods}, c} <- Enum.with_index(classes),
          do: shape(c, bean?, methods, pkg, artifact)

    keys =
      for {class, _, methods} <- shaped, {_, m} <- methods, do: class.key <> "#m#{m}()V"

    keys = List.to_tuple(keys)

    methods =
      for {class, _, methods} <- shaped,
          {{access, calls, reads?}, m} <- methods,
          do: method(class, m, access, calls, reads?, keys)

    by_key = Map.new(methods, fn {e, _, _} -> {e.key, e} end)

    links =
      for(
        {_, bean, _} = s <- shaped,
        bean != nil,
        do: Link.new("represents", bean.id, elem(s, 0).id)
      ) ++
        for({e, called, _} <- methods, k <- called, do: Link.new("calls", e.id, by_key[k].id)) ++
        for {e, _, true} <- methods, do: Link.new("reads", e.id, table.id)

    elements =
      [artifact, pkg, table] ++
        Enum.flat_map(shaped, fn {c, b, _} -> Enum.reject([c, b], &is_nil/1) end) ++
        Enum.map(methods, &elem(&1, 0))

    layers = elements |> Enum.flat_map(& &1.layers) |> Enum.uniq() |> Enum.sort()

    %SdmapSdk.Output.Input{
      name: "app",
      sources: [%{id: "s", type: "jar", mode: :pinned, snapshot: String.duplicate("a", 64)}],
      elements: Enum.sort_by(elements, & &1.id),
      links: links |> Enum.uniq_by(&Link.sort_key/1) |> Enum.sort_by(&Link.sort_key/1),
      views: [
        %{name: "augmented", layers: layers, abstractions: ["spring"]},
        %{name: "code", layers: layers, abstractions: []}
      ]
    }
  end

  defp shape(c, bean?, methods, pkg, artifact) do
    class =
      Element.new("unit", "s", "com.x.C#{c}",
        name: "C#{c}",
        parent: pkg.id,
        layers: ["java"],
        attributes: %{"kind" => "class", "access" => ["public"], "fields" => []}
      )

    bean =
      if bean?,
        do:
          Element.new("component", "s", class.key,
            name: "Bean#{c}",
            parent: artifact.id,
            layers: ["spring"],
            attributes: %{"framework" => "spring", "stereotypes" => ["service"]}
          )

    {class, bean, Enum.with_index(methods)}
  end

  # A method, the keys of the methods it calls and whether it reads the
  # table; with a control flow if it calls any.
  defp method(class, m, access, calls, reads?, keys) do
    called = calls |> Enum.map(&elem(keys, rem(&1, tuple_size(keys)))) |> Enum.uniq()
    attributes = %{"access" => access, "parameters" => [], "returns" => "void"}

    attributes =
      if called == [],
        do: attributes,
        else:
          Map.put(
            attributes,
            "control_flow",
            flow(Enum.map(called, &%{"kind" => "call", "method" => &1, "line" => 1}))
          )

    {Element.new("function", "s", class.key <> "#m#{m}()V",
       name: "m#{m}()",
       parent: class.id,
       layers: ["java"],
       attributes: attributes
     ), called, reads?}
  end

  defp flow(nodes) do
    all = [%{"kind" => "initial"}] ++ nodes ++ [%{"kind" => "final"}]

    %{
      "nodes" => all,
      "edges" => for(i <- 0..(length(all) - 2), do: %{"from" => i, "to" => i + 1}),
      "regions" => [],
      "truncated" => false
    }
  end

  # The activities of each file of a view (f/ and c/), by the name the
  # page loads it by.
  defp activities(input) do
    for {path, content} <- SdmapWebmap.Uml.files(input),
        [_, base] <- [Regex.run(~r{^(uml/(?:v/[^/]+/)?)(?:f|c)/}, path)],
        reduce: %{} do
      acc ->
        [_, file, json] =
          Regex.run(~r/\ASDMAP_UML\.flows\("([^"]+)",(.*)\);\n\z/s, IO.iodata_to_binary(content))

        # The activities, then the structures they name, if any.
        activities = ("[" <> json <> "]") |> JSON.decode!() |> hd()

        Map.update(
          acc,
          base,
          %{file => activities},
          &Map.put(&1, file, activities)
        )
    end
  end

  defp deeper?(effects), do: Enum.any?(effects, &match?([_, _, _, _, 1], &1))

  # The nodes that show an effect further in but open nothing.
  defp dead_ends(files) do
    for {file, all} <- files,
        {key, activity} <- all,
        node <- activity["nodes"],
        dead <- dead(node, file, files),
        do: {file, key, dead}
  end

  defp dead(["action", _, label, n, _, _, [target, effects]], _file, files) do
    if deeper?(effects) and get_in(files, [target, to_string(n)]) == nil, do: [label], else: []
  end

  defp dead(["internal", _, _, _, _, _, [_, _, steps, _]], file, files) do
    for [label, ref, effects] <- steps,
        deeper?(effects),
        opened(ref, file, files) == nil,
        do: label
  end

  defp dead(_node, _file, _files), do: []

  defp opened([file, key], _file, files), do: get_in(files, [file, key])
  defp opened(key, file, files) when is_binary(key), do: get_in(files, [file, key])
  defp opened(nil, _file, _files), do: nil

  property "every call with effects further in opens an activity" do
    check all(classes <- app(), max_runs: 60) do
      for {_view, files} <- activities(input(classes)) do
        assert dead_ends(files) == []
      end
    end
  end
end

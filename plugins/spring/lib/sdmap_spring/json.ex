# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapSpring.Json do
  @moduledoc """
  The getters that Spring MVC calls when it writes what a handler returns as
  JSON: `intercepts` links from them to the handler, after it returned.

  They are those of the class that a method with a response body returns, also
  in a `ResponseEntity` or a collection, and of the classes that these getters
  return, and so on, each once, up to five objects inside each other; the warning
  `limit_exceeded` names a handler with more. Jackson calls the public `getX()` and `isX()`
  without parameters, unless `@JsonIgnore` is on them or on their field.

  Only getters that lead to a call with an effect count
  (`SdmapJavaArchive.Implied.effect?/1`); those that give a field would tell nothing.
  A getter surely runs if it is one of the object that each `return` of the handler
  creates. Otherwise it is possible: a list may be empty, a value null, and an
  object of a class below may have another getter.

  Each getter and the methods it leads to are read once, so the work grows
  with the code.
  """

  alias SdmapJavaArchive.Implied
  alias SdmapJavaFlow.Types
  alias SdmapSdk.{Diagnostic, Element, Link}
  alias SdmapSpring.{AnnotationCode, Java, Web}

  @ignore "com.fasterxml.jackson.annotation.JsonIgnore"

  # The most objects inside each other that are followed: each handler would
  # get the getters of all of a long chain.
  @levels 5

  @doc "The links to the handlers of the `controllers`, and what was cut."
  @spec links(AnnotationCode.context(), Java.t(), [Element.t()]) :: {[Link.t()], [Diagnostic.t()]}
  def links(called, java, controllers) do
    handlers =
      for class <- controllers,
          {method, _} <- Web.handlers(java, class, &Web.mapped?(java, &1)),
          not Web.view_controller?(java, class) or Web.response_body?(java, method),
          roots = classes(java, method),
          roots != [],
          uniq: true,
          do: {method, roots}

    acting = handlers |> Enum.flat_map(&elem(&1, 1)) |> getters(java, %{}) |> acting(java)

    found = for {method, roots} <- handlers, do: {method, nested(roots, acting, %{}, @levels)}
    deep = for {method, {_classes, true}} <- found, do: too_deep(java, method)

    links =
      for {method, {classes, _}} <- found,
          requests = requests(classes, acting, created(method)),
          requests != [],
          {links, _missing} =
            AnnotationCode.links(called, method, requests,
              mechanism: "pipeline",
              binding: "global",
              stage: "handling"
            ),
          link <- links,
          do: link

    {links, deep}
  end

  # The classes with a getter that acts, or that lead to one, level by level, and
  # whether there are more below the last.
  defp nested(level, acting, seen, left) do
    level = for class <- level, is_map_key(acting, class), not is_map_key(seen, class), do: class

    cond do
      level == [] ->
        {Map.keys(seen), false}

      left == 0 ->
        {Map.keys(seen), true}

      true ->
        seen = Enum.reduce(level, seen, &Map.put(&2, &1, true))
        level |> Enum.flat_map(&elem(acting[&1], 1)) |> nested(acting, seen, left - 1)
    end
  end

  defp too_deep(java, method) do
    Diagnostic.warning(
      :limit_exceeded,
      "#{method.key}: getters of more than #{@levels} objects inside each other are not followed",
      %{"source" => java.artifact.source, "item" => "artifact", "element" => method.id}
    )
  end

  defp requests(classes, acting, created) do
    for class <- Enum.sort(classes), %{key: key} <- elem(acting[class], 0) do
      %{what: {:method, key}, phase: "after_returning", order: nil, possible: created != [class]}
    end
  end

  # The classes that the handler returns an object of, if it creates each one.
  defp created(%{attributes: %{"control_flow" => %{"nodes" => nodes}}}) do
    by_number = nodes |> Enum.with_index() |> Map.new(fn {node, i} -> {i, node} end)

    Enum.uniq(
      for %{"kind" => "return"} = node <- nodes do
        case by_number[node["value"]["node"]] do
          %{"kind" => "create", "class" => class} -> class
          _ -> nil
        end
      end
    )
  end

  defp created(_method), do: []

  # The classes of the map that a method returns, also as the item of another type.
  defp classes(java, %{attributes: a}) do
    for [type] <- Regex.scan(~r/[\w.$]+/, a["generic_returns"] || a["returns"] || ""),
        is_map_key(java.types, type),
        uniq: true,
        do: type
  end

  # The getters of the classes and of those that they return, by class.
  defp getters([], _java, found), do: found

  defp getters([type | rest], java, found) when is_map_key(found, type),
    do: getters(rest, java, found)

  defp getters([type | rest], java, found) do
    class = java.types[type]
    fields = Java.fields(java, class)

    own =
      for {method, annotations} <- Web.handlers(java, class, &getter?/1),
          on_field = get_in(fields, [property(method), "annotations"]) || [],
          not Java.has?(java, annotations ++ on_field, @ignore),
          do: method

    getters(Enum.flat_map(own, &classes(java, &1)) ++ rest, java, Map.put(found, type, own))
  end

  defp getter?(%{attributes: a} = method),
    do:
      "public" in (a["access"] || []) and a["parameters"] == [] and property(method) != nil and
        a["returns"] != "void"

  defp property(method) do
    case Regex.run(~r/^(?:get|is)([A-Z])(\w*)$/, Java.method_name(method)) do
      [_, "C", "lass"] -> nil
      [_, first, rest] -> String.downcase(first) <> rest
      nil -> nil
    end
  end

  # By class, its getters that have an effect, and the classes that its getters return
  # from which one is reached.
  defp acting(getters, java) do
    types = Java.described_types(java)
    called = getters |> Map.values() |> Enum.concat() |> called(java, types, %{})
    acts = for {key, {true, _to}} <- called, do: key
    callers = for({key, {_, to}} <- called, t <- to, do: {t, key}) |> grouped()
    acting = reached(acts, &(callers[&1] || []))

    own =
      Map.new(getters, fn {type, all} -> {type, Enum.filter(all, &is_map_key(acting, &1.key))} end)

    next = Map.new(getters, fn {type, all} -> {type, Enum.flat_map(all, &classes(java, &1))} end)
    from = for({type, to} <- next, t <- to, do: {t, type}) |> grouped()
    leading = reached(for({type, [_ | _]} <- own, do: type), &(from[&1] || []))

    for {type, _} <- leading, into: %{} do
      {type, {own[type], Enum.filter(next[type], &is_map_key(leading, &1))}}
    end
  end

  defp grouped(pairs), do: Enum.group_by(pairs, &elem(&1, 0), &elem(&1, 1))

  # What the methods call: whether something with an effect, and which methods of the map.
  defp called([], _java, _types, found), do: found

  defp called([%{key: key} | rest], java, types, found) when is_map_key(found, key),
    do: called(rest, java, types, found)

  defp called([method | rest], java, types, found) do
    keys = for %{"method" => key} when is_binary(key) <- nodes(method), uniq: true, do: key
    {inside, outside} = Enum.split_with(keys, &(Java.method(java, &1) != nil))
    to = for key <- inside, m <- Types.runs(types, java, key, true), uniq: true, do: m
    found = Map.put(found, method.key, {Enum.any?(outside, &Implied.effect?/1), keys(to)})
    called(to ++ rest, java, types, found)
  end

  defp keys(methods), do: for(m <- methods, do: m.key)

  defp nodes(method), do: get_in(method.attributes, ["control_flow", "nodes"]) || []

  # All that is reached from `open` by `next`, each once.
  defp reached(open, next, seen \\ %{})
  defp reached([], _next, seen), do: seen

  defp reached([one | open], next, seen) do
    if is_map_key(seen, one),
      do: reached(open, next, seen),
      else: reached(next.(one) ++ open, next, Map.put(seen, one, true))
  end
end

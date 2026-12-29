# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapReach.Errors do
  @moduledoc """
  Which errors may come out of the methods that handlers of errors intercept
  (`errors` of a function in the specification), so that a handler counts only
  where its error may occur (`SdmapSdk.Aspect.Index`).

  An error whose class the map has, with a constructor, occurs only where the
  code creates one, or one of a class below it, whose constructor calls that of
  the class above. It counts for each method that leads there: by its
  calls, or by the code that intercepts it or what it calls. Two
  ways to get an error are not in the calls: one that a static initializer
  creates may be thrown anywhere, and a method that hands on the class of an error,
  as in `orElseThrow(Missing.class)`, counts as one that creates it. Any other
  error, such as one of a library, may always occur.

  The errors of a handler itself get to no other handler of the same place, so
  none counts for its method.

  Where an analyzer has said which handler gets the one error that a method
  always ends with (`handled_by`), that stays only if nothing else that
  intercepts the method may end the call before, or catch the error.
  """

  alias SdmapReach.{CallTargets, Effects, Interceptions, Returns}
  alias SdmapSdk.Aspect.Index
  alias SdmapSdk.{Element, Link}

  @doc "The elements, those that handlers of errors intercept with their `errors`."
  @spec settle([Element.t()], [Link.t()], CallTargets.t(), %{String.t() => Element.t()}) ::
          [Element.t()]
  def settle(elements, links, targets, by_id) do
    {handlers, others} = Enum.split_with(links, &handles?/1)
    decided = for %{attributes: %{"errors" => _}} = e <- elements, into: MapSet.new(), do: e.id

    if handlers == [] and decided == MapSet.new(),
      do: elements,
      else: settle(elements, {handlers, others}, decided, targets, by_id)
  end

  defp settle(elements, {handlers, others}, decided, targets, by_id) do
    places = Enum.reduce(decided, by_id, &undecided/2) |> places(handlers, others)
    created = created(places, elements, by_id)
    handling = for l <- handlers, is_map_key(places, l.from), into: MapSet.new(), do: l.from

    found = found(created, elements, others, targets, by_id)
    intercepted = intercepted(decided, by_id, others)

    Enum.map(elements, fn %{id: id} = element ->
      cond do
        id in handling -> put(element, %{"possible" => []})
        id in decided and id not in intercepted -> element
        is_map_key(places, id) -> with_errors(element, places[id], created, found)
        true -> put(element, nil)
      end
    end)
  end

  defp undecided(id, by_id), do: Map.update!(by_id, id, &put(&1, nil))

  defp handles?(%Link{type: "intercepts", attributes: %{"error_handling" => _}} = link),
    do: Index.error_handler?(link)

  defp handles?(_link), do: false

  # The errors that the handlers of each method name.
  defp places(by_id, handlers, links) do
    index = Index.new(by_id, for(%{type: "represents"} = l <- links, do: l))

    for(
      l <- handlers,
      id <- Index.places(index, l),
      match?(%{type: "function"}, by_id[id]),
      do: {id, Index.handled(l)}
    )
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
    |> Map.new(fn {id, named} -> {id, named |> Enum.concat() |> Enum.uniq() |> Enum.sort()} end)
  end

  # The constructors of the named errors that the map has, by class.
  defp created(places, elements, by_id) do
    named = for {_id, errors} <- places, error <- errors, into: MapSet.new(), do: error

    for(
      %{type: "function", attributes: %{"kind" => "constructor"}} = c <- elements,
      %{key: class} <- [by_id[c.parent]],
      class in named,
      do: {class, c.id}
    )
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
  end

  # The errors of the map that each method may lead to, and those that may
  # occur anywhere.
  defp found(created, _elements, _links, _targets, _by_id) when created == %{},
    do: {fn _id -> [] end, []}

  defp found(created, elements, links, targets, by_id) do
    own = for {error, ids} <- created, id <- ids, do: made(id, error)
    handed = handed(elements, created)

    follow = %{
      implementations: CallTargets.implementations(targets, by_id),
      reached: CallTargets.reached(targets),
      callbacks: alongside(links, by_id)
    }

    %{by_method: all, entered: entered} =
      Effects.reached(Enum.sort(own ++ handed), links, by_id, follow)

    reached = fn id ->
      case {entered, all} do
        {%{^id => %{^id => {errors, _possible}}}, _} -> errors
        {%{^id => _}, _} -> []
        {_, %{^id => {_direct, errors, _possible}}} -> errors
        _ -> []
      end
    end

    anywhere =
      for %{type: "function", attributes: %{"kind" => "static_initializer"}, id: id} <- elements,
          error <- reached.(id),
          uniq: true,
          do: error

    {reached, anywhere}
  end

  defp made(id, error), do: {id, error, %Link{type: "calls", from: id, to: id}}

  # The code that gets the class of an error, by its short name as the code has it.
  defp handed(elements, created) do
    above = above(elements, created)

    for %{type: "function", attributes: %{"control_flow" => %{"nodes" => nodes}}} = e <- elements,
        %{"arguments" => arguments} <- nodes,
        text when is_binary(text) <- arguments,
        error <- Map.get(above, text, []),
        uniq: true,
        do: made(e.id, error)
  end

  # The named errors that a class is or is below, by `Name.class`.
  defp above(elements, created) do
    supers = for %{type: "unit"} = e <- elements, into: %{}, do: {e.key, e.attributes["super"]}
    below = supers |> Enum.group_by(&elem(&1, 1), &elem(&1, 0)) |> Map.delete(nil)

    for {error, _ids} <- created, class <- below(error, below), reduce: %{} do
      acc -> Map.update(acc, short(class) <> ".class", [error], &[error | &1])
    end
  end

  defp below(class, below),
    do: Map.keys(SdmapReach.Origins.leading([class], below))

  defp short(class), do: class |> String.split([".", "$"]) |> List.last()

  # The code that intercepts methods and what they use, as if they called it.
  defp alongside(links, by_id) do
    places = Interceptions.places(by_id, links)

    entered =
      for %{type: type} = l when type in ["exposes", "listens", "handles"] <- links,
          code <- Map.get(places.entered, l.to, []),
          do: {l.from, code}

    pairs =
      for({id, gates} <- places.outer, {_gate, codes} <- gates, code <- codes, do: {id, code}) ++
        for({id, round} <- places.within, {_key, codes} <- round, code <- codes, do: {id, code}) ++
        entered

    for {id, code} <- Enum.uniq(pairs),
        do: {id, %Link{type: "intercepts", from: code, to: id}, {code, :possible}}
  end

  # Of these methods, those that code intercepts that may catch the error.
  defp intercepted(decided, by_id, links) do
    index =
      Index.new(by_id, for(%{type: t} = l <- links, t in ["intercepts", "represents"], do: l))

    for id <- decided,
        Enum.any?(Index.interceptors(index, id), &(not Returns.passes_on?(by_id[&1.from]))),
        into: MapSet.new(),
        do: id
  end

  defp with_errors(element, named, created, {reached, anywhere}) do
    if Enum.any?(named, &is_map_key(created, &1)) do
      occur = MapSet.new(reached.(element.id) ++ anywhere)

      put(element, %{
        "possible" => Enum.filter(named, &(&1 in occur or not is_map_key(created, &1)))
      })
    else
      put(element, nil)
    end
  end

  defp put(element, nil),
    do: %{element | attributes: Map.delete(element.attributes, "errors")}

  defp put(element, errors),
    do: %{element | attributes: Map.put(element.attributes, "errors", errors)}
end

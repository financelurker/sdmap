# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapReach.Errors do
  @moduledoc """
  Which errors may come out of the methods that handlers of errors intercept
  (`errors` of a function in the specification), so that a handler counts only
  where its error may occur (`SdmapSdk.Aspect.Index`).

  An error whose class the map has, with a constructor, occurs only where the
  code creates one, or one of a class below it, and nothing on the way to the
  method catches it (`SdmapReach.Escapes`). It counts for each method that leads
  there: by its calls, by the code that intercepts it or what it calls, or by an event
  that code listens to before the method goes on. Two
  ways to get an error are not in the calls: one that a static initializer
  creates may be thrown anywhere, and a method that hands on the class of an error,
  as in `orElseThrow(Missing.class)`, counts as one that creates it.

  Any other error may always occur, unless an analyzer that knows the framework
  says that only code which the method leads to may cause it (`errors_from`,
  for this alone):

    * `library`: a library, or the code of the map that creates one. So a method
      that leads to no code outside the map but that of the standard library has
      none of these;
    * `calls`: the same, or the standard library;
    * `created`: only the code of the map that creates one.

  To create an error of the standard library causes no other, so an analyzer of a
  language leaves in each `control_flow` the classes of that library which the method
  creates objects of, those of errors with the known ones above (`platform`).

  The errors of a handler itself get to no other handler of the same place, so
  none counts for its method. Nor does a handler count for a constructor or a
  lambda of the class that it stands for: who calls the method gets its errors.

  Where an analyzer has said which handler gets the one error that a method
  always ends with (`handled_by`), that stays only if nothing else that
  intercepts the method may end the call before, or catch the error.
  """

  alias SdmapReach.{
    CallTargets,
    Concurrent,
    Dispatch,
    Effects,
    Escapes,
    Interceptions,
    Origins,
    Places,
    Returns
  }

  alias SdmapSdk.{Aspect, Element, Link}
  alias SdmapSdk.Aspect.Index

  @doc """
  The elements, those that handlers of errors intercept with their `errors`, and those that
  other code intercepts `after_throwing` with `always`, if they always end with an error.
  """
  @spec settle([Element.t()], [Link.t()], CallTargets.t(), %{String.t() => Element.t()}) ::
          [Element.t()]
  def settle(elements, links, targets, by_id) do
    {handlers, others} = Enum.split_with(links, &handles?/1)

    elements =
      if handlers == [],
        do: Enum.map(elements, &Escapes.without_helpers/1),
        else: decide(elements, {handlers, others}, targets, by_id)

    always(elements, others, by_id)
  end

  # The methods that always end with an error, where code runs only because of that.
  defp always(elements, links, by_id) do
    runs = Enum.filter(links, &(&1.type == "intercepts" and Index.on_failure?(&1)))
    index = Index.new(by_id, for(%{type: "represents"} = l <- links, runs != [], do: l))

    # What is inside of that code, and what goes on without an answer.
    inside = fn links ->
      links
      |> Enum.drop_while(&(not Index.on_failure?(&1)))
      |> Enum.reject(&(Index.on_failure?(&1) or Concurrent.async?(by_id[&1.from])))
    end

    sure =
      for(l <- runs, id <- Index.places(index, l), do: id)
      |> Returns.always_failing(links, by_id, inside)

    Enum.map(elements, &if(&1.id in sure, do: always(&1), else: &1))
  end

  defp always(%{attributes: attributes} = element),
    do: put(element, attributes |> Map.get("errors", %{}) |> Map.put("always", true))

  defp decide(elements, {handlers, others}, targets, by_id) do
    said = said(elements, "errors")
    from = said(elements, "errors_from")
    places = said |> Map.keys() |> Enum.reduce(by_id, &undecided/2) |> places(handlers, others)
    created = created(places, elements, by_id)
    handling = for l <- handlers, is_map_key(places, l.from), into: MapSet.new(), do: l.from
    intercepted = intercepted(Map.keys(said), by_id, others)
    found = found(created, asked(from), elements, others, targets, by_id)

    Enum.map(elements, fn %{id: id} = element ->
      element = Escapes.without_helpers(element)

      cond do
        id in handling -> put(element, %{"possible" => []})
        is_map_key(said, id) and id not in intercepted -> element
        true -> with_errors(element, places[id], created, only_from(from[id]), found)
      end
    end)
  end

  # What analyzers have said of the methods.
  defp said(elements, name) do
    for %{id: id, attributes: %{^name => said}} <- elements, into: %{}, do: {id, said}
  end

  defp inner?(%{attributes: %{"kind" => kind}}) when kind in ~w(constructor static_initializer),
    do: true

  defp inner?(method), do: Dispatch.lambda?(method)

  # The errors that not everything may cause, or nil.
  defp asked(from) when from == %{}, do: nil

  defp asked(from) do
    for {_id, by_kind} <- from, {_kind, errors} <- by_kind, e <- errors, into: MapSet.new(), do: e
  end

  # For each error that not everything may cause, what may.
  defp only_from(nil), do: %{}

  defp only_from(by_kind),
    do: for({from, errors} <- by_kind, error <- errors, into: %{}, do: {error, from})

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
    constructors(elements, by_id, &(&1 in named))
  end

  defp constructors(elements, by_id, asked?) do
    for(
      %{type: "function", attributes: %{"kind" => "constructor"}} = c <- elements,
      %{key: class} <- [by_id[c.parent]],
      asked?.(class),
      do: {class, c.id}
    )
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
  end

  # The errors of the map that each method may lead to and the kinds of code
  # outside it, and the errors that may occur anywhere.
  defp found(created, asked, elements, links, targets, by_id) do
    if created == %{} and asked == nil,
      do: {fn _id -> [] end, []},
      else: follow(created, asked, elements, links, targets, by_id)
  end

  defp follow(created, asked, elements, links, targets, by_id) do
    own = for {error, ids} <- created, id <- ids, do: made(id, error)
    handed = handed(elements, created)
    outside = if asked, do: outside(elements, asked, by_id), else: []

    follow = %{
      implementations: CallTargets.implementations(targets, by_id),
      reached: CallTargets.reached(targets),
      callbacks: alongside(links, by_id)
    }

    %{own: own, all: named} = Effects.numbered(own ++ handed ++ outside)
    %{by_method: all, entered: entered} = Effects.reached(own, links, by_id, follow)

    escapes = escapes(created, handed, elements, links, follow, by_id)
    out? = &(match?({:outside, _}, &1) or &2 in Map.fetch!(escapes, &1))

    reached = fn id ->
      for place <- id |> led_to(entered, all) |> Places.to_list(),
          error = elem(named, place),
          out?.(error, id),
          do: error
    end

    anywhere =
      for %{type: "function", attributes: %{"kind" => "static_initializer"}, id: id} <- elements,
          error <- reached.(id),
          is_binary(error),
          uniq: true,
          do: error

    {reached, anywhere}
  end

  # What a method may lead to; for entries alone, what it does for them.
  defp led_to(id, entered, all) do
    case {entered, all} do
      {%{^id => %{^id => {errors, _unsure}}}, _} -> errors
      {%{^id => _}, _} -> []
      {_, %{^id => {_direct, errors, _unsure}}} -> errors
      _ -> []
    end
  end

  # The methods that each error of the map may come out of.
  defp escapes(created, handed, elements, links, follow, by_id) do
    below = below_each(elements, created)
    constructors = constructors(elements, by_id, &is_map_key(below, &1))
    handing = Enum.group_by(handed, &elem(&1, 1), &elem(&1, 0))

    classes =
      Map.new(below, fn {class, named} ->
        {class,
         {Map.get(constructors, class, []), Enum.flat_map(named, &Map.get(handing, &1, []))}}
      end)

    out = Escapes.find(classes, edges(links, follow, by_id), by_id)

    for {class, named} <- below, error <- named, reduce: %{} do
      acc -> Map.update(acc, error, out[class], &MapSet.union(&1, out[class]))
    end
  end

  defp edges(links, %{implementations: below, reached: reached} = follow, by_id) do
    calls =
      for %{type: "calls", from: from, to: to} = l <- links,
          target <- Dispatch.followed_in(l, reached[{from, to}], below, by_id),
          do: {from, target, l}

    beside =
      for %{type: "intercepts", to: to, from: code} <- links,
          Aspect.provided?(by_id[to]),
          do: {to, code, nil}

    calls ++
      beside ++
      for({id, link, {code, _runs}} <- follow.callbacks, do: {id, code, thrown_at(link)})
  end

  defp before_commit?(%{attributes: a}),
    do: a["phase"] == "before_commit" and a["synchronous"] != false

  # An error of a listener comes to where the code sends the event.
  defp thrown_at(%{type: "publishes"} = link), do: link
  defp thrown_at(_link), do: nil

  # The methods that leave the code of the map: for the standard library, any
  # other, or an error that they create; what the map has no code of may do anything.
  defp outside(elements, asked, by_id) do
    with_code =
      for %{type: "function", attributes: %{"control_flow" => _}, key: key} <- elements,
          into: MapSet.new(),
          do: key

    interceptors = for {id, e} <- by_id, Aspect.provided?(e), do: leaving(id, :library)

    for %{type: "function", id: id} = m <- elements,
        kind <- leaves(m, with_code, asked),
        reduce: interceptors do
      own -> [leaving(id, kind) | own]
    end
  end

  defp leaving(id, kind),
    do: {id, {:outside, kind}, %Link{type: "calls", from: id, to: id}}

  defp leaves(
         %{attributes: %{"control_flow" => %{"truncated" => false} = flow}},
         with_code,
         asked
       ) do
    platform = flow["platform"] || %{}
    # An error of a field or a parameter that it throws may come from anywhere.
    given = for %{"value" => v} <- flow["thrown"] || [], not is_map_key(v, "node"), do: :library

    kinds =
      for %{"method" => key} = node <- flow["nodes"],
          key not in with_code,
          kind <- causes(node, platform, asked),
          do: kind

    Enum.uniq(given ++ kinds)
  end

  defp leaves(_method, _with_code, _asked), do: [:library]

  defp causes(%{"standard_library" => true}, _platform, _asked), do: [:standard]

  defp causes(%{"kind" => "create", "class" => class}, platform, asked) do
    case platform do
      %{^class => []} -> [:standard]
      %{^class => above} -> for error <- [class | above], error in asked, do: error
      _ -> if class in asked, do: [:library, class], else: [:library]
    end
  end

  defp causes(_node, _platform, _asked), do: [:library]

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
    for {class, named} <- below_each(elements, created), reduce: %{} do
      acc -> Map.update(acc, short(class) <> ".class", named, &(named ++ &1))
    end
  end

  # The named errors that each class is or is below, by the class.
  defp below_each(elements, created) do
    supers = for %{type: "unit"} = e <- elements, into: %{}, do: {e.key, e.attributes["super"]}
    below = supers |> Enum.group_by(&elem(&1, 1), &elem(&1, 0)) |> Map.delete(nil)

    for {error, _ids} <- created,
        class <- Map.keys(Origins.leading([error], below)),
        reduce: %{},
        do: (acc -> Map.update(acc, class, [error], &[error | &1]))
  end

  defp short(class), do: class |> String.split([".", "$"]) |> List.last()

  # The code that intercepts methods and what they use, and that listens to their events in
  # the same transaction, as if they called it.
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

    beside =
      for {id, code} <- Enum.uniq(pairs),
          do: {id, %Link{type: "intercepts", from: code, to: id}, {code, :possible}}

    beside ++ heard(links)
  end

  # Senders lead to the contract of an event, and that to its listeners.
  defp heard(links) do
    heard =
      for %{type: "listens"} = l <- links,
          before_commit?(l) or Concurrent.fails_sender?(l),
          do: l

    # Before the commit, the code that sent the event has left its handlers.
    contracts = MapSet.new(heard, & &1.to)
    later = for %{attributes: %{"phase" => _}} = l <- heard, into: MapSet.new(), do: l.to

    for(l <- heard, do: {l.to, l, {l.from, :possible}}) ++
      for %{type: "publishes"} = l <- links, l.to in contracts do
        attributes = if l.to in later, do: %{}, else: Map.take(l.attributes, ["nodes"])
        {l.from, %{l | attributes: attributes}, {l.to, :possible}}
      end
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

  defp with_errors(element, nil, _created, _only, _found), do: put(element, nil)

  defp with_errors(element, named, created, only, {reached, anywhere}) do
    cond do
      inner?(element) ->
        put(element, %{"possible" => []})

      Enum.any?(named, &(is_map_key(created, &1) or is_map_key(only, &1))) ->
        occur = MapSet.new(reached.(element.id) ++ anywhere)
        put(element, %{"possible" => Enum.filter(named, &occurs?(&1, created, only, occur))})

      true ->
        put(element, nil)
    end
  end

  defp occurs?(error, created, _only, occur) when is_map_key(created, error), do: error in occur

  defp occurs?(error, _created, only, occur) do
    kinds =
      case only do
        %{^error => "created"} -> [error]
        %{^error => "library"} -> [error, :library]
        %{^error => "calls"} -> [error, :library, :standard]
        _ -> nil
      end

    kinds == nil or Enum.any?(kinds, &({:outside, &1} in occur))
  end

  defp put(element, nil),
    do: %{element | attributes: Map.delete(element.attributes, "errors")}

  defp put(element, errors),
    do: %{element | attributes: Map.put(element.attributes, "errors", errors)}
end

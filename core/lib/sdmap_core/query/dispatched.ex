# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapCore.Query.Dispatched do
  @moduledoc """
  The methods that the dispatched calls of a map may reach, for the
  queries: `mark/2` puts on each `calls` link with `dispatch: true` what
  `SdmapReach.Dispatch.reached/2` has for it, the ids of the methods that
  the places in the caller's code reach together, as outputs that draw
  the code show them. A link that it has nothing for stays as it is, and
  a query then follows every method that overrides or implements the
  called one, as the specification says.

  The mark is no attribute of the map: it travels on the links from the
  whole map through the projection of a view (which must keep it and join
  it where it makes one link of several, see `merged/3`) into the index,
  where `split/1` takes it off the links again.

  A second mark travels with it as far as the links stay apart: the ids
  of the methods that such a call reaches for sure
  (`SdmapReach.Dispatch.certain/2`), which `certain/1` reads.

  A third one, on any `calls` link, is the object that the call is made
  on (`SdmapReach.Passing.find/2`), which `objects/1` reads: it decides
  whether the call passes a proxy.

  A fourth one, on a link of any type, says that the code follows it only under a
  condition (`SdmapReach.Surely.conditional_links/2`), which `conditional/1` reads.

  A fifth one, on a `calls` link, has the variants of the called method that the calls lead to
  by the constants they give (`SdmapReach.Given`), which `apart/2` puts in its place.
  """

  alias SdmapReach.{CallTargets, Dispatch, Given, Saves, Surely}
  alias SdmapSdk.{Element, Link}

  @mark "sdmap.reaches"
  @certain "sdmap.certain"
  @object "sdmap.object"
  @conditional "sdmap.conditional"
  @given "sdmap.given"
  @marks [@mark, @certain, @object, @conditional, @given]

  @doc """
  The links of the whole map, those that code follows only under a condition marked so,
  the `calls` links with the object they are made on, the dispatched ones with the
  ids of the methods they may reach, and the links of callbacks with what these run for the
  class of the object, which `targets` has. Links that are marked
  already stay.
  """
  @spec mark([Link.t()], CallTargets.t()) :: [Link.t()]
  def mark(links, targets) do
    reached = CallTargets.reached(targets)
    certain = CallTargets.certain(targets)
    passing = CallTargets.passing(targets)
    conditional = CallTargets.conditional(targets)
    given = CallTargets.given(targets)
    callbacks = given.callbacks
    called = called(given)

    links
    |> Enum.map(fn
      %Link{type: "calls", attributes: a} = l when not is_map_key(a, @mark) ->
        at = {l.from, l.to}
        a = a |> marked(@object, passing[at]) |> marked(@given, called[at])
        dispatched? = a["dispatch"] == true
        a = if dispatched?, do: marked(a, @mark, reached[at]), else: a
        %{l | attributes: if(dispatched?, do: marked(a, @certain, certain[at]), else: a)}

      %Link{type: "intercepts", from: from, to: to, attributes: a} = l
      when is_map_key(callbacks, {from, to}) ->
        name = callbacks[{from, to}]

        %{
          l
          | attributes: Map.put(a, @given, [{:callback, {from, to}, name, given.variants[name]}])
        }

      l ->
        l
    end)
    |> Enum.map(&conditional(&1, Surely.mark(conditional, &1)))
  end

  # By the calling and the called method, the variants that each variant of the first calls.
  defp called(%{variants: variants, calls: calls}) do
    of = &(variants |> Map.get(&1, {&1}) |> elem(0))

    found =
      for {from, called} <- calls,
          {to, names} <- called,
          do: {
            {of.(from), linked(to)},
            {from, to, for({name, i} <- names, do: {name, i, variants[name]})}
          }

    Enum.group_by(found, &elem(&1, 0), &elem(&1, 1))
  end

  # The method that the link of a call leads to.
  defp linked({:picked, named, _runs}), do: named
  defp linked(to), do: to

  defp marked(attributes, _mark, nil), do: attributes
  defp marked(attributes, mark, ids), do: Map.put(attributes, mark, ids)

  @doc "What the dispatched calls of marked links reach for sure, by the `from` and `to` of the link."
  @spec certain([Link.t()]) :: %{{String.t(), String.t()} => [String.t()]}
  def certain(links) do
    for %Link{attributes: %{@certain => ids}} = l <- links, into: %{}, do: {{l.from, l.to}, ids}
  end

  @doc "The objects that the calls of marked links are made on, by the `from` and `to` of the link."
  @spec objects([Link.t()]) :: SdmapReach.Passing.t()
  def objects(links) do
    for %Link{attributes: %{@object => object}} = l <- links,
        into: %{},
        do: {{l.from, l.to}, object}
  end

  @doc "The marked links that code follows only under a condition, as `SdmapReach.Surely` has them."
  @spec conditional([Link.t()]) :: Surely.links()
  def conditional(links) do
    Surely.links(for %Link{attributes: %{@conditional => mark}} = l <- links, do: {l, mark})
  end

  @doc "Whether a marked link is one that code follows only under a condition."
  @spec conditional?(Link.t()) :: boolean()
  def conditional?(link), do: is_map_key(link.attributes, @conditional)

  @doc "The link with what `SdmapReach.Surely.mark/2` says of it as its mark."
  @spec conditional(Link.t(), boolean() | :each | nil) :: Link.t()
  def conditional(link, mark) when mark in [nil, false], do: link

  def conditional(link, mark),
    do: %{link | attributes: Map.put(link.attributes, @conditional, mark)}

  @doc """
  The links without their marks, and the marks: the ids of the methods a
  dispatched call may reach, by the `from` and `to` of its link.
  """
  @spec split([Link.t()]) :: {[Link.t()], %{{String.t(), String.t()} => [String.t()]}}
  def split(links) do
    Enum.map_reduce(links, %{}, fn
      %Link{attributes: %{@mark => ids} = a} = l, acc ->
        {%{l | attributes: Map.drop(a, @marks)}, Map.put(acc, {l.from, l.to}, ids)}

      %Link{attributes: a} = l, acc
      when is_map_key(a, @certain) or is_map_key(a, @object) or is_map_key(a, @conditional) or
             is_map_key(a, @given) ->
        {%{l | attributes: Map.drop(a, @marks)}, acc}

      l, acc ->
        {l, acc}
    end)
  end

  @typedoc "Elements and links with methods apart, and by the id of each of these the one that it stands for."
  @type apart :: {[Element.t()], [Link.t()], %{String.t() => String.t()}}

  @doc """
  The elements and marked links with what methods do for the constants of a call
  (`SdmapReach.Given.apart/3`), and with what calls save (`SdmapReach.Saves.apart/2`), apart,
  also in the marks. The last map has by the id of each the one that it stands for.
  """
  @spec apart([Element.t()], [Link.t()]) :: apart()
  def apart(elements, links), do: elements |> given_apart(links) |> saves_apart()

  @doc "What `given_apart/2` gave, as `apart/2` has it."
  @spec saves_apart(apart()) :: apart()
  def saves_apart({elements, links, given}) do
    {elements, links, of} = Saves.apart(elements, links)

    links =
      if of == %{},
        do: links,
        else:
          Enum.map(links, &if(is_map_key(of, &1.to), do: marks_apart(&1, of[&1.to]), else: &1))

    {elements, links, Map.merge(given, of)}
  end

  @doc "As `apart/2`, with what methods do for the constants of a call alone."
  @spec given_apart([Element.t()], [Link.t()]) :: apart()
  def given_apart(elements, links) do
    marks = for %Link{attributes: %{@given => found}} <- links, mark <- found, do: mark
    {callbacks, marks} = Enum.split_with(marks, &match?({:callback, _, _, _}, &1))
    calling = for {_, _, called} <- marks, {name, _, one} <- called, into: %{}, do: {name, one}

    given = %{
      variants: for({:callback, _, name, one} <- callbacks, into: calling, do: {name, one}),
      callbacks: for({:callback, at, name, _} <- callbacks, into: %{}, do: {at, name}),
      cut: [],
      calls:
        Enum.group_by(marks, &elem(&1, 0), fn {_, to, called} ->
          {to, Enum.map(called, fn {name, i, _} -> {name, i} end)}
        end)
        |> Map.new(fn {from, called} -> {from, Map.new(called)} end)
    }

    {elements, links, of, conditional} = Given.apart(given, elements, links)

    own = fn
      link when is_map_key(of, link.from) ->
        link = %{link | attributes: Map.delete(link.attributes, @conditional)}
        conditional(link, Surely.mark(conditional, link))

      link ->
        link
    end

    # A call that leads to a variant is not dispatched.
    plain = &if(is_map_key(of, &1.to), do: undispatched(own.(&1)), else: own.(&1))
    {elements, if(of == %{}, do: links, else: Enum.map(links, plain)), of}
  end

  defp undispatched(link), do: %{link | attributes: Map.drop(link.attributes, [@mark, @certain])}

  defp marks_apart(%{to: to, attributes: a} = link, id) do
    ids = fn ids -> Enum.map(ids, &if(&1 == id, do: to, else: &1)) end

    marks =
      for {mark, found} when mark in [@mark, @certain] <- a, into: %{}, do: {mark, ids.(found)}

    %{link | attributes: Map.merge(a, marks)}
  end

  @doc """
  What the calls of the map with these `links` run, from the marks that
  `split/1`, `certain/1` and `objects/1` gave; `by_id` has its elements.
  """
  @spec targets([Link.t()], map(), map(), map(), %{String.t() => Element.t()}) :: CallTargets.t()
  def targets(links, reaches, certain, objects, by_id) do
    overriders =
      links
      |> Enum.filter(&(&1.type in ["overrides", "implements"]))
      |> Enum.group_by(& &1.to, & &1.from)

    below = Map.new(overriders, fn {id, _} -> {id, below([id], overriders, %{}, id)} end)
    made = links |> Enum.filter(&(&1.type == "represents")) |> Dispatch.made(by_id)
    CallTargets.of(reaches, certain, objects, below, made)
  end

  defp below([], _overriders, seen, id), do: seen |> Map.delete(id) |> Map.keys()

  defp below([id | rest], overriders, seen, start) do
    if is_map_key(seen, id),
      do: below(rest, overriders, seen, start),
      else: below(Map.get(overriders, id, []) ++ rest, overriders, Map.put(seen, id, true), start)
  end

  @doc """
  The `attributes` of a link that stands for the `links` to `to`: for calls, with the mark of them all: what the dispatched ones reach
  together, and the method itself for a call that is not dispatched. No
  mark if one of the dispatched calls has none, or if the link itself is
  not dispatched. Of what they reach for sure it keeps only that one of
  them reaches nothing for sure. The object is that of the calls if all have
  the same, and so is what they save (`saves`). Code follows the link only under a
  condition if it follows each of them so.
  """
  @spec merged(map(), [Link.t()], String.t()) :: map()
  def merged(attributes, links, to) do
    attributes =
      attributes
      |> Map.drop([@certain, @object, @conditional, @given, "saves"])
      |> reaching(links, to)

    unsure? = is_map_key(attributes, @mark) and Enum.any?(links, &(&1.attributes[@certain] == []))
    attributes = if unsure?, do: Map.put(attributes, @certain, []), else: attributes

    Enum.reduce([@object, @conditional, @given, "saves"], attributes, fn name, attributes ->
      case links |> Enum.map(& &1.attributes[name]) |> Enum.uniq() do
        [same] -> marked(attributes, name, same)
        _several -> attributes
      end
    end)
  end

  defp reaching(%{"dispatch" => true} = attributes, links, to) do
    ids =
      Enum.reduce_while(links, [], fn
        %Link{attributes: %{"dispatch" => true, @mark => ids}}, acc -> {:cont, ids ++ acc}
        %Link{attributes: %{"dispatch" => true}}, _acc -> {:halt, nil}
        _direct, acc -> {:cont, [to | acc]}
      end)

    if ids != nil and Enum.any?(links, &is_map_key(&1.attributes, @mark)),
      do: Map.put(attributes, @mark, ids |> Enum.uniq() |> Enum.sort()),
      else: Map.delete(attributes, @mark)
  end

  defp reaching(attributes, _links, _to), do: Map.delete(attributes, @mark)
end

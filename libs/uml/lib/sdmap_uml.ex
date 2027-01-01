# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapUml do
  @moduledoc """
  UML diagrams of a Software Documentation Map.

  The diagrams nest: a component diagram of each artifact, the package
  diagram of its code, a class diagram per package, the tables of its
  database, and so on (see `SdmapUml.Build`). The model is plain structs
  (`SdmapUml.Node`, `SdmapUml.Member`, `SdmapUml.Edge`); `SdmapUml.Layout` places
  it for drawing, and `SdmapUml.Mermaid` writes each diagram as Mermaid text.
  `SdmapUml.View` projects the map onto a view first, so that representing
  elements (such as Spring beans) stand for what they represent.
  `SdmapUml.Sequence` adds sequence diagrams of the map's entry points, built
  from its `calls` links.

  Everything here is a pure function of the elements and links it is
  given: the same map gives the same diagrams and the same text, whatever
  the order of its elements and links.
  """

  @doc "The nested UML diagrams of a map's elements and links. See `SdmapUml.Build.build/3`."
  @spec diagrams([SdmapSdk.Element.t()], [SdmapSdk.Link.t()]) :: [SdmapUml.Node.t()]
  defdelegate diagrams(elements, links), to: SdmapUml.Build, as: :build

  @doc """
  The nested UML diagrams of a view's elements and links, with the full
  map they were projected from (see `SdmapUml.view/3`), so that components
  show their contracts, public operations and lower levels. See
  `SdmapUml.Build.build/3`.
  """
  @spec diagrams(
          [SdmapSdk.Element.t()],
          [SdmapSdk.Link.t()],
          SdmapUml.Build.full()
        ) ::
          [SdmapUml.Node.t()]
  defdelegate diagrams(elements, links, full), to: SdmapUml.Build, as: :build

  @doc "The elements and links a view shows. See `SdmapUml.View.project/3`."
  @spec view([SdmapSdk.Element.t()], [SdmapSdk.Link.t()], SdmapUml.View.t()) ::
          {[SdmapSdk.Element.t()], [SdmapSdk.Link.t()]}
  defdelegate view(elements, links, view), to: SdmapUml.View, as: :project

  @doc "The Mermaid text of every diagram. See `SdmapUml.Mermaid.diagrams/1`."
  @spec mermaid([SdmapUml.Node.t()]) :: [SdmapUml.Mermaid.diagram()]
  defdelegate mermaid(roots), to: SdmapUml.Mermaid, as: :diagrams

  @typedoc "The Mermaid text of the sequence diagram of one entry point."
  @type sequence :: %{
          node: String.t(),
          path: [String.t()],
          type: :sequence_diagram,
          text: String.t(),
          entry: SdmapSdk.Element.t(),
          leaves: [
            %{
              contract: SdmapSdk.Element.t(),
              open: boolean(),
              happens: SdmapReach.Effects.happens()
            }
          ]
        }

  @doc """
  The Mermaid sequence diagram of every entry point of the map, `depth`
  levels of calls deep (see `SdmapUml.Sequence`), in the order of
  `SdmapUml.Sequence.entry_points/2`.

  `node` identifies the diagram (the entry element and its method), `path`
  is `["Sequences", <entry element's name>]`. `targets` is what the calls of
  the map run, if the caller has it. `entry` is the entry element, and
  `leaves` the contracts that its flow requests or sends to, however deep,
  also below what the diagram shows and through what code of the map
  takes on of them (`leaves/4`), so that a reader can say where it goes
  on in other maps.
  """
  @spec sequences(
          [SdmapSdk.Element.t()],
          [SdmapSdk.Link.t()],
          pos_integer(),
          SdmapReach.CallTargets.t() | nil
        ) :: [sequence()]
  def sequences(elements, links, depth, targets \\ nil) when is_integer(depth) and depth > 0 do
    targets = targets || SdmapReach.CallTargets.find(elements, links)
    {targets, elements, links, _of} = SdmapReach.CallTargets.apart(targets, elements, links)
    by_id = Map.new(elements, &{&1.id, &1})
    calls = SdmapUml.Sequence.calls(links)
    crossings = SdmapUml.Sequence.crossings(elements, links)
    dispatches = SdmapUml.Sequence.dispatches(elements, links, targets)
    builders = SdmapUml.Prepare.builders(elements)
    aspects = SdmapUml.Sequence.aspects(elements, links, targets)
    reached = reached(elements, links, by_id, crossings, targets)
    unread? = SdmapReach.Words.unread?(elements)

    for entry <- SdmapUml.Sequence.entry_points(elements, links) do
      %{
        node: "sequence/" <> entry.element.id <> "/" <> entry.method.id,
        path: ["Sequences", entry.element.name],
        type: :sequence_diagram,
        text:
          SdmapUml.Sequence.mermaid(
            Map.put(entry, :unread, unread?),
            depth,
            by_id,
            calls,
            crossings,
            dispatches,
            builders,
            aspects
          ),
        entry: entry.element,
        leaves: leaves(reached, entry.method.id, by_id)
      }
    end
  end

  # What the methods request or send to, themselves and by all that they
  # run, as `SdmapUml.Effects.reached/5` finds it: a request or message
  # goes on in the methods of the map that take it on (`crossings`), the
  # one of several that answers a request only possibly. With the
  # contracts that code of the map takes on (`taken`).
  defp reached(elements, links, by_id, crossings, targets) do
    facts = SdmapUml.Effects.facts(elements, links, by_id, targets)

    own =
      for {from, %{type: type, to: to} = l} <- facts.leaving,
          type in ["requests", "publishes"] and is_map_key(by_id, to),
          do: {from, to, l}

    onward =
      for {from, uses} <- crossings,
          %{contract: c, handlers: handlers, possible: may} <- uses,
          h <- handlers do
        one_of? = c.type != "channel" and length(handlers) > 1
        runs = if one_of? or MapSet.member?(may, h.id), do: %{"runs" => "possible"}, else: %{}
        %SdmapSdk.Link{type: "calls", from: from, to: h.id, attributes: runs}
      end

    taken =
      for {_from, uses} <- crossings,
          u <- uses,
          u.handlers != [],
          into: MapSet.new(),
          do: u.contract.id

    [reached] =
      SdmapUml.Effects.reached(facts, links, by_id, [SdmapReach.Effects.numbered(own)], onward)

    Map.put(reached, :taken, taken)
  end

  # The contracts that `reached` says a method requests or sends to: each
  # with whether no code of the map takes it on (`open`), and whether the
  # flow reaches it only possibly; sorted by name and id.
  defp leaves(reached, method, by_id) do
    {_direct, all, unsure} = Map.get(reached.by_method, method, {[], [], {[], [], []}})

    for {i, happens} <- SdmapReach.Effects.with_happens(all, unsure),
        id = elem(reached.all, i),
        c = by_id[id] do
      %{contract: c, open: id not in reached.taken, happens: happens}
    end
    |> Enum.sort_by(&{&1.contract.name, &1.contract.id})
  end
end

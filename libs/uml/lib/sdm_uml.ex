# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmUml do
  @moduledoc """
  UML diagrams of a Software Documentation Map.

  The diagrams nest: a component diagram of each artifact, the package
  diagram of its code, a class diagram per package, the tables of its
  database, and so on (see `SdmUml.Build`). The model is plain structs
  (`SdmUml.Node`, `SdmUml.Member`, `SdmUml.Edge`); `SdmUml.Layout` places
  it for drawing, and `SdmUml.Mermaid` writes each diagram as Mermaid text.
  `SdmUml.View` projects the map onto a view first, so that representing
  elements (such as Spring beans) stand for what they represent.
  `SdmUml.Sequence` adds sequence diagrams of the map's entry points, built
  from its `calls` links.

  Everything here is a pure function of the elements and links it is
  given: the same map gives the same diagrams and the same text, whatever
  the order of its elements and links.
  """

  @doc "The nested UML diagrams of a map's elements and links. See `SdmUml.Build.build/3`."
  @spec diagrams([SdmSdk.Element.t()], [SdmSdk.Link.t()]) :: [SdmUml.Node.t()]
  defdelegate diagrams(elements, links), to: SdmUml.Build, as: :build

  @doc """
  The nested UML diagrams of a view's elements and links, with the full
  map they were projected from (see `SdmUml.view/3`), so that components
  show their contracts, public operations and lower levels. See
  `SdmUml.Build.build/3`.
  """
  @spec diagrams(
          [SdmSdk.Element.t()],
          [SdmSdk.Link.t()],
          {[SdmSdk.Element.t()], [SdmSdk.Link.t()]}
        ) ::
          [SdmUml.Node.t()]
  defdelegate diagrams(elements, links, full), to: SdmUml.Build, as: :build

  @doc "The elements and links a view shows. See `SdmUml.View.project/3`."
  @spec view([SdmSdk.Element.t()], [SdmSdk.Link.t()], SdmUml.View.t()) ::
          {[SdmSdk.Element.t()], [SdmSdk.Link.t()]}
  defdelegate view(elements, links, view), to: SdmUml.View, as: :project

  @doc "The nested layout of the diagrams. See `SdmUml.Layout.layout/1`."
  @spec layout([SdmUml.Node.t()]) :: SdmUml.Layout.t()
  defdelegate layout(roots), to: SdmUml.Layout

  @doc "The Mermaid text of every diagram. See `SdmUml.Mermaid.diagrams/1`."
  @spec mermaid([SdmUml.Node.t()]) :: [SdmUml.Mermaid.diagram()]
  defdelegate mermaid(roots), to: SdmUml.Mermaid, as: :diagrams

  @typedoc "The Mermaid text of the sequence diagram of one entry point."
  @type sequence :: %{
          node: String.t(),
          path: [String.t()],
          type: :sequence_diagram,
          text: String.t()
        }

  @doc """
  The Mermaid sequence diagram of every entry point of the map, `depth`
  levels of calls deep (see `SdmUml.Sequence`), in the order of
  `SdmUml.Sequence.entry_points/2`.

  `node` identifies the diagram (the entry element and its method), `path`
  is `["Sequences", <entry element's name>]`.
  """
  @spec sequences([SdmSdk.Element.t()], [SdmSdk.Link.t()], pos_integer()) :: [sequence()]
  def sequences(elements, links, depth) when is_integer(depth) and depth > 0 do
    by_id = Map.new(elements, &{&1.id, &1})
    calls = SdmUml.Sequence.calls(links)
    crossings = SdmUml.Sequence.crossings(elements, links)
    dispatches = SdmUml.Sequence.dispatches(elements, links)
    builders = SdmUml.Prepare.builders(elements)
    aspects = SdmUml.Sequence.aspects(elements, links)

    for entry <- SdmUml.Sequence.entry_points(elements, links) do
      %{
        node: "sequence/" <> entry.element.id <> "/" <> entry.method.id,
        path: ["Sequences", entry.element.name],
        type: :sequence_diagram,
        text:
          SdmUml.Sequence.mermaid(
            entry,
            depth,
            by_id,
            calls,
            crossings,
            dispatches,
            builders,
            aspects
          )
      }
    end
  end
end

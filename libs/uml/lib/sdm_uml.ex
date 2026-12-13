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

  Everything here is a pure function of the elements and links it is
  given: the same map gives the same diagrams and the same text, whatever
  the order of its elements and links. Callers pass the map as it is after
  filtering by visibility, so the diagrams contain nothing an output may
  not show.
  """

  @doc "The nested UML diagrams of a map's elements and links. See `SdmUml.Build.build/2`."
  @spec diagrams([SdmSdk.Element.t()], [SdmSdk.Link.t()]) :: [SdmUml.Node.t()]
  defdelegate diagrams(elements, links), to: SdmUml.Build, as: :build

  @doc "The nested layout of the diagrams. See `SdmUml.Layout.layout/1`."
  @spec layout([SdmUml.Node.t()]) :: SdmUml.Layout.t()
  defdelegate layout(roots), to: SdmUml.Layout

  @doc "The Mermaid text of every diagram. See `SdmUml.Mermaid.diagrams/1`."
  @spec mermaid([SdmUml.Node.t()]) :: [SdmUml.Mermaid.diagram()]
  defdelegate mermaid(roots), to: SdmUml.Mermaid, as: :diagrams
end

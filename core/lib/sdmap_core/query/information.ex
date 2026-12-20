# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapCore.Query.Information do
  @moduledoc """
  Where the data of a class, a data type or a table meets a human, as the
  specification's "Information" says: the interactions that `carries` it
  and the screens, areas and UI elements that `presents` it.

  From a table (`dataset`) it goes to the classes that `maps` to it, and
  from a class to the classes whose values reach it through `copies` and
  `derives` links (a form object copied into its entity, a projection
  derived from it), as far as they lead, each class once. Each `carries`
  or `presents` link to one of these classes is an entry, with the class
  it ends at and the fields the link names.

  Entries are sorted by the class's key, the link type, the key of the
  element, then its id, so the result does not depend on the order of the
  map.
  """

  alias SdmapSdk.{Element, Link}

  @max_classes 1_000

  @typedoc """
  An entry: the `carries` or `presents` link, the interaction or the
  element of the user interface it comes from, and the class or data type
  it ends at.
  """
  @type entry :: %{link: Link.t(), element: Element.t(), class: Element.t()}

  @typedoc "How the entries read the map: the links into an element, and an element by id."
  @type access :: %{
          incoming: (String.t() -> [Link.t()]),
          element: (String.t() -> Element.t() | nil)
        }

  @doc "The entries of an element (a class, a data type or a table); none for other elements."
  @spec of(Element.t(), access()) :: [entry()]
  def of(%Element{} = element, access) do
    classes =
      case element.type do
        "dataset" -> element |> sources(access, "maps") |> reaching(access)
        t when t in ["class", "data_type"] -> reaching([element], access)
        _ -> []
      end

    for class <- classes,
        link <- access.incoming.(class.id),
        link.type in ["carries", "presents"],
        from = access.element.(link.from),
        from != nil and from.type in ~w(interaction screen area ui_element) do
      %{link: link, element: from, class: class}
    end
    |> Enum.sort_by(&{&1.class.key, &1.link.type, &1.element.key, &1.element.id})
  end

  # The classes whose `type` links lead to the element.
  defp sources(element, access, type) do
    for l <- access.incoming.(element.id),
        l.type == type,
        e = access.element.(l.from),
        e != nil,
        do: e
  end

  # The classes and the classes that reach them through `copies` and
  # `derives`, each once, breadth first.
  defp reaching(start, access), do: reach(start, MapSet.new(start, & &1.id), start, access)

  defp reach([], _seen, acc, _access), do: Enum.sort_by(acc, &{&1.key, &1.id})

  defp reach(frontier, seen, acc, access) do
    next =
      for e <- frontier,
          type <- ["copies", "derives"],
          from <- sources(e, access, type),
          not MapSet.member?(seen, from.id),
          uniq: true,
          do: from

    if MapSet.size(seen) + length(next) > @max_classes,
      do: Enum.sort_by(acc, &{&1.key, &1.id}),
      else: reach(next, MapSet.union(seen, MapSet.new(next, & &1.id)), acc ++ next, access)
  end
end

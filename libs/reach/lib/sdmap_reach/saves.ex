# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapReach.Saves do
  @moduledoc """
  What a call saves (`saves` of a `calls` link): a function without code, such as
  the `save` of a repository, creates or updates the record of the object that it
  gets, and the call may tell which of the two.
  """

  alias SdmapSdk.{Element, Link}

  @events %{"create" => "persist", "update" => "update"}

  @doc "The `reads` or `writes` link of a called function as it is for a call that `saves` so."
  @spec at(Link.t(), String.t()) :: Link.t()
  def at(%Link{attributes: %{"operations" => operations} = a} = link, saves) do
    case Enum.filter(operations, &(&1["object"] != nil and is_map_key(@events, &1["operation"]))) do
      [%{"object" => object} = one, %{"object" => object} = other] ->
        others = for o <- [one, other], o["operation"] != saves, do: o
        a = %{a | "operations" => operations -- others}
        %{link | attributes: with_events(a, for(o <- others, do: @events[o["operation"]]))}

      _ ->
        link
    end
  end

  def at(link, _saves), do: link

  defp with_events(%{"lifecycle" => lifecycle} = a, others),
    do: %{a | "lifecycle" => Enum.map(lifecycle, &%{&1 | "events" => &1["events"] -- others})}

  defp with_events(a, _others), do: a

  @doc """
  The elements and links with a function of its own for each way that calls
  save by it, and by its id the id of the one that it stands for: a reader that
  goes through each function once then finds what each call runs.
  """
  @spec apart([Element.t()], [Link.t()]) ::
          {[Element.t()], [Link.t()], %{String.t() => String.t()}}
  def apart(elements, links) do
    saved = for %{type: "calls", attributes: %{"saves" => s}, to: to} <- links, do: {to, s}

    case Enum.uniq(saved) do
      [] ->
        {elements, links, %{}}

      saved ->
        of = Enum.group_by(saved, &elem(&1, 0), &elem(&1, 1))
        own = for %{id: id} = e when is_map_key(of, id) <- elements, s <- of[id], do: own(e, s)

        named = named(links)
        links = Enum.flat_map(links, &apart(&1, of, named))
        {elements ++ own, links, for({id, s} <- saved, into: %{}, do: {id(id, s), id})}
    end
  end

  defp apart(%{type: "calls", attributes: %{"saves" => saves}} = link, _of, _named),
    do: [%{link | to: id(link.to, saves)}]

  # What intercepts or implements the function does so at each of these calls.
  defp apart(%{type: type, to: to} = link, of, _named)
       when type != "calls" and is_map_key(of, to),
       do: [link | for(s <- of[to], do: %{link | to: id(to, s)})]

  defp apart(%{from: from} = link, of, _named) when is_map_key(of, from),
    do: [link | for(s <- of[from], do: %{at(link, s) | from: id(from, s)})]

  defp apart(%{attributes: %{"calls" => %{} = calls} = a} = link, _of, named) do
    calls = Map.new(calls, fn {from, ids} -> {from, Enum.map(ids, &named.(from, &1))} end)
    [%{link | attributes: %{a | "calls" => calls}}]
  end

  defp apart(link, _of, _named), do: [link]

  # What the link of an entry names for a call (`calls`).
  defp named(links) do
    saves =
      for %{type: "calls", attributes: %{"saves" => s}} = l <- links,
          into: %{},
          do: {{l.from, l.to}, id(l.to, s)}

    &Map.get(saves, {&1, &2}, &2)
  end

  defp own(element, saves), do: %{element | id: id(element.id, saves)}

  defp id(id, saves),
    do: :sha256 |> :crypto.hash([id, " ", saves]) |> Base.encode16(case: :lower)
end

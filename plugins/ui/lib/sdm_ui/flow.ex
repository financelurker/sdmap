# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmUi.Flow do
  @moduledoc """
  The flow of the interactions in a map, as a pure function of its
  elements and links (see `SdmUi.Analyzer`).

  From each `interaction` it follows the elements that `offers` it, their
  `requests` links to operations, the code that `exposes` those
  operations (the same contract id, or the same technology and namespace
  with overlapping address patterns, by `SdmSpec.Pattern`), the templates
  that code `renders`, and the screens and areas that `represents` those
  templates. Nothing here depends on the order of the input.
  """

  alias SdmSdk.{Element, Link, Ui}
  alias SdmSpec.Pattern

  @states ~w(screen area)
  @structure ~w(screen area ui_element)

  @typedoc """
  What the flow adds: `leads_to` links, the `outcomes` of interactions
  that have none yet, and new `diagnostics` of screens and areas, by
  element id. Lists are sorted.
  """
  @type t :: %{
          leads_to: [Link.t()],
          outcomes: %{SdmSpec.Id.t() => [map()]},
          diagnostics: %{SdmSpec.Id.t() => [map()]}
        }

  @doc """
  The outcome of an interaction whose next state is known from the code
  that serves its request, but not whether it is a success or a failure:
  `unspecified`.
  """
  @spec unspecified() :: String.t()
  def unspecified, do: "unspecified"

  @doc "The flow of the interactions among `elements` and `links`."
  @spec build([Element.t()], [Link.t()]) :: t()
  def build(elements, links) do
    by_id = Map.new(elements, &{&1.id, &1})
    index = index(links, by_id)
    served = served_by(by_id, index)

    interactions =
      elements
      |> Enum.filter(&(&1.type == "interaction"))
      |> Enum.sort_by(& &1.id)

    {leads_to, outcomes} =
      Enum.reduce(interactions, {[], %{}}, fn interaction, {links, outcomes} ->
        targets = targets(interaction, index, served)
        flow(interaction, targets, links, outcomes)
      end)

    %{
      leads_to: Enum.sort_by(leads_to, &Link.sort_key/1),
      outcomes: outcomes,
      diagnostics: diagnostics(by_id, index, served)
    }
  end

  # The links by type, as maps from one end to the sorted other ends.
  defp index(links, by_id) do
    links = Enum.filter(links, &(Map.has_key?(by_id, &1.from) and Map.has_key?(by_id, &1.to)))

    forward = fn type, from_types, to_types ->
      links
      |> Enum.filter(fn l ->
        l.type == type and (from_types == :any or by_id[l.from].type in from_types) and
          by_id[l.to].type in to_types
      end)
      |> Enum.group_by(& &1.from, & &1.to)
      |> Map.new(fn {k, v} -> {k, v |> Enum.uniq() |> Enum.sort()} end)
    end

    backward = fn map ->
      map
      |> Enum.flat_map(fn {from, tos} -> Enum.map(tos, &{&1, from}) end)
      |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
      |> Map.new(fn {k, v} -> {k, v |> Enum.uniq() |> Enum.sort()} end)
    end

    offers = forward.("offers", @structure, ["interaction"])
    requests = forward.("requests", @structure, ["operation"])
    exposes = forward.("exposes", :any, ["operation"])
    renders = forward.("renders", :any, ["template"])
    represents = forward.("represents", @states, ["template"])

    %{
      by_id: by_id,
      offered_by: backward.(offers),
      offers: offers,
      requests: requests,
      exposed_by: backward.(exposes),
      renders: renders,
      shown_by: backward.(represents)
    }
  end

  # For each operation that an element of a user interface requests, the
  # code that serves it: what exposes an operation with the same contract
  # id, or else one of the same technology and namespace whose address
  # patterns overlap with its own.
  defp served_by(by_id, index) do
    exposed =
      index.exposed_by
      |> Map.keys()
      |> Enum.map(&by_id[&1])
      |> Enum.filter(&contract(&1))

    by_contract = Enum.group_by(exposed, &contract(&1)["id"])
    by_space = Enum.group_by(exposed, &space/1)

    index.requests
    |> Map.values()
    |> List.flatten()
    |> Enum.uniq()
    |> Map.new(fn op_id ->
      op = by_id[op_id]
      {op_id, serving(op, by_contract, by_space, index)}
    end)
  end

  defp serving(op, by_contract, by_space, index) do
    case contract(op) do
      nil ->
        []

      %{"id" => contract_id} ->
        by_contract
        |> Map.get(contract_id, [])
        |> case do
          [] -> overlapping(op, Map.get(by_space, space(op), []))
          exact -> exact
        end
        |> Enum.flat_map(&Map.fetch!(index.exposed_by, &1.id))
        |> Enum.uniq()
        |> Enum.sort()
    end
  end

  # The operations among `others` whose address patterns overlap with
  # those of `op`, by the rules of its technology.
  defp overlapping(op, others) do
    paths = Pattern.contract_paths(op.attributes)
    technology = contract(op)["technology"]

    Enum.filter(others, fn other ->
      Pattern.best_overlap(technology, paths, Pattern.contract_paths(other.attributes)) != nil
    end)
  end

  defp contract(%Element{attributes: %{"contract" => %{"id" => _} = contract}}), do: contract
  defp contract(_), do: nil

  defp space(op), do: {contract(op)["technology"], contract(op)["namespace"]}

  # The screens and areas that the code serving the interaction's
  # requests renders.
  defp targets(interaction, index, served) do
    for offerer <- Map.get(index.offered_by, interaction.id, []),
        op <- Map.get(index.requests, offerer, []),
        method <- Map.get(served, op, []),
        template <- Map.get(index.renders, method, []),
        state <- Map.get(index.shown_by, template, []),
        uniq: true,
        do: state
  end

  defp flow(_interaction, [], links, outcomes), do: {links, outcomes}

  # Outcomes cannot change: an interaction that has outcomes gets
  # `leads_to` links only if the unspecified outcome is one of them.
  defp flow(interaction, targets, links, outcomes) do
    name = unspecified()
    new = Enum.map(targets, &Ui.leads_to(interaction, &1, [name], heuristic: true))

    case interaction.attributes["outcomes"] do
      nil ->
        {new ++ links,
         Map.put(outcomes, interaction.id, Ui.outcomes([Ui.outcome(name, heuristic: true)]))}

      existing ->
        if Enum.any?(existing, &(&1["name"] == name)),
          do: {new ++ links, outcomes},
          else: {links, outcomes}
    end
  end

  # `unserved_request` for each request of an element that offers an
  # interaction to an operation that no code of the map serves, if code of
  # the map serves operations of the same technology and namespace; at the
  # nearest screen or area, once.
  defp diagnostics(by_id, index, served) do
    spaces =
      index.exposed_by
      |> Map.keys()
      |> Enum.map(&by_id[&1])
      |> Enum.filter(&contract/1)
      |> MapSet.new(&space/1)

    for {offerer, _} <- index.offers,
        op_id <- Map.get(index.requests, offerer, []),
        op = by_id[op_id],
        contract(op) != nil,
        MapSet.member?(spaces, space(op)),
        Map.get(served, op_id, []) == [],
        state = state_of(by_id[offerer], by_id),
        state != nil,
        diagnostic = unserved(by_id[offerer], op),
        not Enum.member?(Map.get(state.attributes, "diagnostics", []), diagnostic) do
      {state.id, diagnostic}
    end
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
    |> Map.new(fn {id, list} -> {id, Ui.diagnostics(list)} end)
  end

  defp unserved(offerer, op) do
    location = get_in(offerer.attributes, ["ui", "location"]) || %{}

    Ui.diagnostic("unserved_request", "ui",
      path: location["path"],
      line: location["line"],
      column: location["column"],
      detail: contract(op)["address"]
    )
  end

  defp state_of(nil, _by_id), do: nil
  defp state_of(%Element{type: type} = e, _by_id) when type in @states, do: e

  defp state_of(%Element{type: "ui_element", parent: parent}, by_id),
    do: parent_state(parent, by_id)

  defp state_of(_e, _by_id), do: nil

  defp parent_state(nil, _by_id), do: nil

  defp parent_state(id, by_id) do
    case by_id[id] do
      %Element{type: type} = e when type in @states -> e
      %Element{type: "ui_element", parent: parent} -> parent_state(parent, by_id)
      _ -> nil
    end
  end
end

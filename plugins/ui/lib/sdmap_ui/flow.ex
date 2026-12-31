# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapUi.Flow do
  @moduledoc """
  The flow of the interactions in a map, as a pure function of its
  elements and links (see `SdmapUi.Analyzer`).

  From each `interaction` it follows the elements that `offers` it, their
  `requests` links to operations, the code that `exposes` those
  operations (the same contract id, or else the same technology and
  namespace and joined by `matches`), the templates
  that code `renders`, and the screens and areas that `represents` those
  templates. Nothing here depends on the order of the input.
  """

  alias SdmapSdk.{Element, Link, Ui}
  alias SdmapSpec.{Pattern, PatternPairs}

  @states ~w(screen area)
  @max_redirects 3
  @structure ~w(screen area ui_element)

  @typedoc """
  What the flow adds: `leads_to` links, the `outcomes` of interactions
  that have none yet, and new `diagnostics` of screens and areas, by
  element id. Lists are sorted.
  """
  @type t :: %{
          leads_to: [Link.t()],
          outcomes: %{SdmapSpec.Id.t() => [map()]},
          diagnostics: %{SdmapSpec.Id.t() => [map()]}
        }

  @doc """
  The outcome of an interaction whose next state is known from the code
  that serves its request, but not whether it is a success or a failure:
  `unspecified`.
  """
  @spec unspecified() :: String.t()
  def unspecified, do: "unspecified"

  @doc """
  The flow of the interactions among `elements` and `links`. `progress` is
  called with the number of interactions done and their total after each
  one; the flow does not depend on it.
  """
  @spec build([Element.t()], [Link.t()], (non_neg_integer(), pos_integer() -> any())) :: t()
  def build(elements, links, progress \\ fn _done, _total -> :ok end) do
    by_id = Map.new(elements, &{&1.id, &1})
    index = index(links, by_id)
    served = served_by(by_id, index)

    interactions =
      elements
      |> Enum.filter(&(&1.type == "interaction"))
      |> Enum.sort_by(& &1.id)

    redirects = redirects(by_id, index)

    total = length(interactions)

    {leads_to, outcomes} =
      interactions
      |> Enum.with_index(1)
      |> Enum.reduce({[], %{}}, fn {interaction, done}, {links, outcomes} ->
        ends = ends(interaction, index, served, redirects)
        result = flow(interaction, ends, links, outcomes)
        progress.(done, total)
        result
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
    matches = forward.("matches", ["operation"], ["operation"])

    by_view =
      for e <- Map.values(by_id),
          e.type == "template",
          view = e.attributes["view_name"],
          is_binary(view),
          reduce: %{} do
        acc -> Map.update(acc, view, [e.id], &[e.id | &1])
      end
      |> Map.new(fn {k, v} -> {k, Enum.sort(v)} end)

    %{
      by_id: by_id,
      by_view: by_view,
      offered_by: backward.(offers),
      offers: offers,
      requests: requests,
      exposed_by: backward.(exposes),
      renders: renders,
      shown_by: backward.(represents),
      matched: Map.merge(matches, backward.(matches), fn _, a, b -> Enum.sort(a ++ b) end)
    }
  end

  # For each operation that an element of a user interface requests, the
  # code that serves it: what exposes an operation with the same contract
  # id, or else one of the same technology and namespace whose address
  # patterns overlap with its own.
  defp served_by(by_id, index) do
    exposed = exposed(by_id, index)

    index.requests
    |> Map.values()
    |> List.flatten()
    |> Enum.uniq()
    |> Map.new(fn op_id ->
      op = by_id[op_id]
      {op_id, serving(op, exposed.by_contract, matched(op, index), index)}
    end)
  end

  # The operations that code of the map exposes, by contract id and by
  # technology and namespace.
  defp exposed(by_id, index) do
    exposed =
      index.exposed_by
      |> Map.keys()
      |> Enum.map(&by_id[&1])
      |> Enum.filter(&contract(&1))

    %{
      by_contract: Enum.group_by(exposed, &contract(&1)["id"]),
      by_space: Enum.group_by(exposed, &space/1)
    }
  end

  # The code that serves an operation: what exposes the same contract, or
  # else those of `overlapping`.
  defp serving(op, by_contract, overlapping, index) do
    case contract(op) do
      nil ->
        []

      %{"id" => contract_id} ->
        by_contract
        |> Map.get(contract_id, overlapping)
        |> Enum.flat_map(&Map.fetch!(index.exposed_by, &1.id))
        |> Enum.uniq()
        |> Enum.sort()
    end
  end

  # The exposed operations that `matches` joins with `op`.
  defp matched(op, index) do
    for id <- Map.get(index.matched, op.id, []),
        is_map_key(index.exposed_by, id),
        other = index.by_id[id],
        contract(other) != nil,
        space(other) == space(op),
        do: other
  end

  defp contract(%Element{attributes: %{"contract" => %{"id" => _} = contract}}), do: contract
  defp contract(_), do: nil

  defp space(op), do: {contract(op)["technology"], contract(op)["namespace"]}

  # How an interaction ends: `{state, outcome}` pairs with the state a
  # human is on afterwards (`nil` if not known), and the outcomes with
  # their feedback. From each method that serves its requests: by the
  # method's `views` where it has them, else by the templates it renders
  # (`unspecified`).
  defp ends(interaction, index, served, redirects) do
    for offerer <- Map.get(index.offered_by, interaction.id, []),
        op_id <- Map.get(index.requests, offerer, []),
        method <- Map.get(served, op_id, []),
        pair <- method_ends(method, contract(index.by_id[op_id])["namespace"], index, redirects),
        uniq: true,
        do: pair
  end

  defp method_ends(method, namespace, index, redirects) do
    case views(index.by_id[method]) do
      [] ->
        for state <- rendered(method, index),
            do: {state, Ui.outcome(unspecified(), heuristic: true)}

      views ->
        for view <- views,
            outcome = view_outcome(view),
            state <- view_states(view, namespace, index, redirects, @max_redirects) |> nils() do
          {state, outcome}
        end
    end
  end

  defp nils([]), do: [nil]
  defp nils(list), do: list

  # The states that the templates a method renders show.
  defp rendered(method, index) do
    for template <- Map.get(index.renders, method, []),
        state <- Map.get(index.shown_by, template, []),
        uniq: true,
        do: state
  end

  @doc """
  The views that an analyzer of a framework records on a method, such as
  `spring.views` (`spec/docs/data-model.md`, "Model attributes and
  views"): the entries of the member `views` of each attribute that is a
  map, by attribute name.
  """
  @spec views(Element.t() | nil) :: [map()]
  def views(%Element{type: "function", attributes: attributes}) do
    for {_name, %{"views" => views}} <- Enum.sort(attributes),
        is_list(views),
        %{"kind" => kind, "target" => target} = view <- views,
        kind in ["view", "redirect", "forward"] and is_binary(target),
        do: view
  end

  def views(_element), do: []

  defp view_outcome(view) do
    name =
      if is_binary(view["outcome"]) and Regex.match?(~r/^[a-z][a-z0-9_]*$/, view["outcome"]),
        do: view["outcome"],
        else: unspecified()

    feedback =
      if name == "error" and validation?(view["condition"]),
        do: [Ui.feedback("validation", side: "backend", heuristic: true)],
        else: []

    # A part of the target that the code computes may name another view.
    guess? = view["heuristic"] == true or String.contains?(view["target"], "{}")
    Ui.outcome(name, feedback: feedback, heuristic: guess?)
  end

  # A branch on the errors of a binding, or a rejected value: the human is
  # told what failed validation.
  defp validation?(condition) when is_binary(condition),
    do: Regex.match?(~r/^(has\w*Errors\(|rejectValue\(|reject\()/, condition)

  defp validation?(_condition), do: false

  # The states a view leads to: the screens and areas showing the
  # templates of its name; for a redirect or a forward, the states that
  # the code serving `GET` of its path in `namespace` shows when it
  # succeeds, from `redirects`.
  defp view_states(%{"kind" => "view", "target" => name}, _namespace, index, _redirects, _depth) do
    for template <- Map.get(index.by_view, name, []),
        state <- Map.get(index.shown_by, template, []),
        uniq: true,
        do: state
  end

  defp view_states(_view, _namespace, _index, _redirects, 0), do: []

  defp view_states(%{"target" => "/" <> _ = path}, namespace, _index, redirects, depth),
    do: Map.get(redirects, {path, namespace, depth}, [])

  defp view_states(_view, _namespace, _index, _redirects, _depth), do: []

  # The states that a redirect or a forward to a path leads to, by path,
  # namespace and the redirects left to follow, for each path that a view
  # names and each namespace of a requested operation. Built once, depth
  # by depth, so that a chain of redirects is followed once and not again
  # for each request, however many methods serve the same path.
  defp redirects(by_id, index) do
    exposed = exposed(by_id, index)

    paths =
      for element <- Map.values(by_id),
          %{"target" => "/" <> _ = path} <- views(element),
          uniq: true,
          do: path

    namespaces =
      for op_id <- index.requests |> Map.values() |> List.flatten(),
          contract = contract(by_id[op_id]),
          contract != nil,
          uniq: true,
          do: contract["namespace"]

    serving =
      Enum.flat_map(namespaces, &serving_paths(paths, &1, exposed, index))

    Enum.reduce(1..@max_redirects, %{}, fn depth, redirects ->
      for {path, namespace, methods} <- serving, into: redirects do
        {{path, namespace, depth}, redirect(methods, namespace, depth, index, redirects)}
      end
    end)
  end

  # The code that serves `GET` of each path in a namespace, as
  # `{path, namespace, methods}`. These paths have no operation in the
  # map: their addresses are compared by the rules of `matches`.
  defp serving_paths(paths, namespace, exposed, index) do
    gets = Enum.map(paths, &{&1, get(&1, namespace)})
    others = Map.get(exposed.by_space, {"http", namespace}, [])
    by_address = Enum.group_by(others, &contract(&1)["address"])

    met =
      "http"
      |> PatternPairs.between(Enum.map(gets, fn {_, op} -> op.name end), Map.keys(by_address))
      |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))

    for {path, op} <- gets do
      overlapping =
        for address <- Map.get(met, op.name, []),
            other <- by_address[address],
            Pattern.variables_fit?(op.attributes, other.attributes),
            do: other

      {path, namespace, serving(op, exposed.by_contract, overlapping, index)}
    end
  end

  # The states that the methods serving a redirect lead to, with the
  # redirects of one depth less from `redirects`.
  defp redirect(methods, namespace, depth, index, redirects) do
    for method <- methods,
        state <- next_states(method, namespace, index, redirects, depth - 1),
        uniq: true,
        do: state
  end

  # The operation `GET` of a path.
  defp get(path, namespace) do
    address = SdmapSpec.Contract.http_address("GET", path)

    %Element{
      id: "",
      type: "operation",
      key: "",
      source: "",
      name: address,
      attributes: %{
        "contract" => SdmapSpec.Contract.attribute("call", "http", namespace, address)
      }
    }
  end

  # What a human sees after `GET` of a method succeeds.
  defp next_states(method, namespace, index, redirects, depth) do
    case views(index.by_id[method]) do
      [] ->
        rendered(method, index)

      views ->
        for view <- views,
            view["outcome"] in [nil, "ok"],
            state <- view_states(view, namespace, index, redirects, depth),
            uniq: true,
            do: state
    end
  end

  defp flow(_interaction, [], links, outcomes), do: {links, outcomes}

  # Outcomes cannot change: an interaction that has outcomes keeps them,
  # and gets `leads_to` links only for outcomes it has.
  defp flow(interaction, ends, links, outcomes) do
    {all, known} =
      case interaction.attributes["outcomes"] do
        nil ->
          all = Ui.outcomes(Enum.map(ends, &elem(&1, 1)))
          {all, MapSet.new(all, & &1["name"])}

        existing ->
          {nil, MapSet.new(existing, & &1["name"])}
      end

    new =
      ends
      |> Enum.filter(fn {state, outcome} ->
        state != nil and MapSet.member?(known, outcome["name"])
      end)
      |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
      |> Enum.sort()
      |> Enum.map(fn {state, outcomes} ->
        guess? = Enum.all?(outcomes, &(&1["heuristic"] == true))
        Ui.leads_to(interaction, state, Enum.map(outcomes, & &1["name"]), heuristic: guess?)
      end)

    {new ++ links, if(all, do: Map.put(outcomes, interaction.id, all), else: outcomes)}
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

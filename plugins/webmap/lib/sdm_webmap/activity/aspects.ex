# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmWebmap.Activity.Aspects do
  @moduledoc """
  The cross-cutting behaviour of methods (see the specification's
  "Cross-cutting behaviour"), as the page draws it in activities: a frame
  for each piece of code that intercepts a method, around the method's
  whole activity and around each call of it.

  `index/2` gathers, from the map's `intercepts` links, what intercepts
  each method: the links to the method itself and to the elements it is
  in (its class, package, artifact, and the components that represent
  them), as `SdmSdk.Aspect.Index` resolves them (with a link's `scope`),
  and, for the activity of a method, the links to the contracts
  that it offers (`exposes`, `listens`, `handles`) with `side: "in"`.

  Each frame is `[label, kind, detail]`, from the outside in, as
  `SdmUml.Aspects` makes it, the same as in Mermaid sequence diagrams.

  Inside them, a call of a method that reads or writes through the life
  of entity objects has a frame for the callbacks that run there
  (`SdmUml.Aspects.callbacks/2`), as `SdmUml.Aspects.json/1` writes it:
  `[label, "callbacks", events, before, after]`.
  """

  alias SdmSdk.Aspect.Index
  alias SdmUml.Aspects

  @typedoc "What intercepts methods and contracts, by element id."
  @type t :: %{
          methods: %{String.t() => [entry()]},
          contracts: %{String.t() => [entry()]},
          offered: %{String.t() => [String.t()]},
          callbacks: %{String.t() => [Aspects.callbacks()]}
        }

  @typedoc "One frame, as `SdmUml.Aspects` describes a link."
  @type entry :: Aspects.entry()

  @offering ~w(exposes listens handles)
  @contracts ~w(operation channel dataset trigger)

  @doc "What intercepts each method and contract of the map."
  @spec index([SdmSdk.Link.t()], %{String.t() => SdmSdk.Element.t()}) :: t()
  def index(links, by_id) do
    intercepts = for %SdmSdk.Link{type: "intercepts"} = l <- links, do: l

    if intercepts == [] do
      %{methods: %{}, contracts: %{}, offered: %{}, callbacks: %{}}
    else
      build(intercepts, links, by_id)
    end
  end

  defp build(intercepts, links, by_id) do
    places = Index.new(by_id, links)

    {to_contracts, to_code} =
      Enum.split_with(intercepts, fn l ->
        match?(%{type: t} when t in @contracts, by_id[l.to])
      end)

    methods =
      for l <- to_code,
          entry = entry(l, by_id),
          m <- Index.places(places, l),
          reduce: %{},
          do: (acc -> Map.update(acc, m, [entry], &[entry | &1]))

    contracts =
      for l <- to_contracts,
          l.attributes["side"] == "in",
          entry = entry(l, by_id),
          reduce: %{},
          do: (acc -> Map.update(acc, l.to, [entry], &[entry | &1]))

    offered =
      for %SdmSdk.Link{type: t, from: f, to: c} <- links,
          t in @offering,
          Map.has_key?(contracts, c),
          reduce: %{},
          do: (acc -> Map.update(acc, f, [c], &[c | &1]))

    %{
      methods: methods,
      contracts: contracts,
      offered: offered,
      callbacks: Aspects.callbacks(by_id, links)
    }
  end

  defp entry(link, by_id), do: Aspects.entry(link, by_id)

  @doc """
  The frames of a method's activity, outermost first: what intercepts the
  method and the contracts it offers, as JSON, or `[]`.
  """
  @spec own(t(), String.t()) :: [list()]
  def own(index, method_id) do
    contracts = Map.get(index.offered, method_id, [])

    (Map.get(index.methods, method_id, []) ++
       Enum.flat_map(contracts, &Map.get(index.contracts, &1, [])))
    |> frames()
  end

  @doc """
  The frames around a call of `callee` from code of the class `caller`,
  outermost first. Only what the call passes is there
  (`SdmSdk.Aspect.Index.passes?/3`): a call from the same class does not
  pass a proxy. The callbacks of the callee's accesses come last.
  """
  @spec call(t(), String.t(), String.t() | nil, String.t() | nil) :: [list()]
  def call(index, callee, callee_class, caller_class) do
    (index.methods
     |> Map.get(callee, [])
     |> Enum.filter(&Index.passes?(&1.link, caller_class, callee_class))
     |> frames()) ++ callbacks(index, callee)
  end

  @doc "The callback frames round a call of a method, as JSON, or `[]`."
  @spec callbacks(t(), String.t()) :: [list()]
  def callbacks(index, method_id),
    do: index |> Map.get(:callbacks, %{}) |> Map.get(method_id, []) |> Enum.map(&Aspects.json/1)

  defp frames(entries), do: entries |> Aspects.frames() |> Enum.map(& &1.json)
end

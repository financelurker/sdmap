# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapWebmap.Activity.Aspects do
  @moduledoc """
  The cross-cutting behaviour of methods (see the specification's
  "Cross-cutting behaviour"), as the page draws it in activities: a frame
  for each piece of code that intercepts a method, around the method's
  whole activity and around each call of it.

  `index/2` gathers, from the map's `intercepts` links, what intercepts
  each method: the links to the method itself and to the elements it is
  in (its class, package, artifact, and the components that represent
  them), as `SdmapSdk.Aspect.Index` resolves them (with a link's `scope`),
  and, for the activity of a method, the links to the contracts
  that it offers (`exposes`, `listens`, `handles`) with `side: "in"`.

  Each frame is `[label, kind, detail]`, from the outside in, as
  `SdmapUml.Aspects` makes it, the same as in Mermaid sequence diagrams.

  A call that leaves code (`requests`, `publishes`) passes what intercepts
  the clients it goes through, then what intercepts its contract with
  `side: "out"` (`SdmapSdk.Aspect.Index.outgoing/2`): `leaving/3` gives
  those frames, the clients' outside, for the page to draw round the
  call's effect.

  Inside them, a call of a method that reads or writes through the life
  of entity objects has a frame for the callbacks that run there
  (`SdmapUml.Aspects.callbacks/2`), as `SdmapUml.Aspects.json/1` writes it:
  `[label, "callbacks", events, before, after]`.
  """

  alias SdmapSdk.Aspect.Index
  alias SdmapUml.Aspects

  @typedoc "What intercepts methods and contracts, by element id."
  @type t :: %{
          methods: %{String.t() => [entry()]},
          contracts: %{String.t() => [entry()]},
          offered: %{String.t() => [String.t()]},
          callbacks: %{String.t() => [Aspects.callbacks()]},
          leaving: %{{String.t(), String.t()} => [list()]},
          stopping: boolean()
        }

  @typedoc "One frame, as `SdmapUml.Aspects` describes a link."
  @type entry :: Aspects.entry()

  @offering ~w(exposes listens handles)
  @leaving ~w(requests publishes)
  @contracts ~w(operation channel dataset trigger)

  @doc "What intercepts each method and contract of the map."
  @spec index([SdmapSdk.Link.t()], %{String.t() => SdmapSdk.Element.t()}) :: t()
  def index(links, by_id) do
    intercepts = for %SdmapSdk.Link{type: "intercepts"} = l <- links, do: l

    if intercepts == [] do
      %{methods: %{}, contracts: %{}, offered: %{}, callbacks: %{}, leaving: %{}, stopping: false}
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
      for %SdmapSdk.Link{type: t, from: f, to: c} <- links,
          t in @offering,
          Map.has_key?(contracts, c),
          reduce: %{},
          do: (acc -> Map.update(acc, f, [c], &[c | &1]))

    %{
      methods: methods,
      contracts: contracts,
      offered: offered,
      callbacks: Aspects.callbacks(by_id, links),
      leaving: leaving_frames(intercepts, links, by_id, places),
      stopping: Enum.any?(intercepts, &(&1.attributes["proceeds"] == "never"))
    }
  end

  # The frames of each call that leaves code and passes any, by the ids
  # of the calling method and the contract.
  defp leaving_frames(intercepts, links, by_id, places) do
    intercepts_to = Enum.group_by(intercepts, & &1.to)

    access = %{
      element: &Map.get(by_id, &1),
      intercepts_to: &Map.get(intercepts_to, &1, []),
      represented_by: &Map.get(places.represented_by, &1, [])
    }

    for %SdmapSdk.Link{type: t} = l <- Enum.sort_by(links, &SdmapSdk.Link.sort_key/1),
        t in @leaving,
        {contract, clients} =
          access |> Index.outgoing(l) |> Enum.split_with(&Map.has_key?(&1.attributes, "side")),
        frames =
          frames(Enum.map(clients, &entry(&1, by_id))) ++
            frames(Enum.map(contract, &entry(&1, by_id))),
        frames != [],
        reduce: %{} do
      acc -> Map.put_new(acc, {l.from, l.to}, frames)
    end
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
  outermost first, and whether the code they stand for lets it run
  (`SdmapSdk.Aspect.Index.runs/1`). Only what the call passes is there
  (`SdmapSdk.Aspect.Index.passes?/3`): a call from the same class does not
  pass a proxy. The callbacks of the callee's accesses come last.
  """
  @spec call(t(), String.t(), String.t() | nil, String.t() | nil) :: {[list()], Index.runs()}
  def call(index, callee, callee_class, caller_class) do
    entries = passed(index, callee, callee_class, caller_class)
    {_links, runs} = entries |> Enum.map(& &1.link) |> Index.runs()
    {frames(entries) ++ callbacks(index, callee), runs}
  end

  defp passed(index, callee, callee_class, caller_class) do
    index.methods
    |> Map.get(callee, [])
    |> Enum.filter(&Index.passes?(&1.link, caller_class, callee_class))
  end

  @doc "Whether what intercepts a call (as in `call/4`) never lets it run."
  @spec stopped?(t(), String.t(), String.t() | nil, String.t() | nil) :: boolean()
  def stopped?(%{stopping: false}, _callee, _callee_class, _caller_class), do: false

  def stopped?(index, callee, callee_class, caller_class) do
    links = for e <- passed(index, callee, callee_class, caller_class), do: e.link
    links != [] and match?({_, :never}, Index.runs(links))
  end

  @doc "The callback frames round a call of a method, as JSON, or `[]`."
  @spec callbacks(t(), String.t()) :: [list()]
  def callbacks(index, method_id),
    do: index |> Map.get(:callbacks, %{}) |> Map.get(method_id, []) |> Enum.map(&Aspects.json/1)

  @doc """
  The frames round a call from the method `method_id` that leaves code
  to the contract `contract_id`, outermost first, as JSON, or `[]`.
  """
  @spec leaving(t(), String.t(), String.t()) :: [list()]
  def leaving(index, method_id, contract_id),
    do: index |> Map.get(:leaving, %{}) |> Map.get({method_id, contract_id}, [])

  defp frames(entries), do: entries |> Aspects.frames() |> Enum.map(& &1.json)
end

# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapUml.Interceptors do
  @moduledoc """
  What intercepts the methods of a map, by method, as the diagrams read it: the
  links to the method itself and to the elements it is in (its class, package,
  artifact, and the components that represent them), as `SdmapSdk.Aspect.Index`
  resolves them (with a link's `scope`), the links with `side: "in"` to the
  contracts that a method offers (`exposes`, `listens`, `handles`), and what
  intercepts steps of a method (`SdmapUml.Sequence.at_steps/3`).
  """

  alias SdmapReach.{Interceptions, Passing}
  alias SdmapSdk.Aspect.Index
  alias SdmapSdk.Link
  alias SdmapUml.{Aspects, Sequence}

  @offering ~w(exposes listens handles)
  @contracts ~w(operation channel dataset trigger)

  @typedoc "What intercepts methods and contracts, by element id (see `SdmapUml.Aspects`)."
  @type t :: %{
          optional(atom()) => term(),
          methods: %{String.t() => [Aspects.entry()]},
          contracts: %{String.t() => [Aspects.entry()]},
          offered: %{String.t() => [String.t()]},
          at_steps: Sequence.at_steps(),
          callbacks: %{String.t() => [Aspects.callbacks()]},
          elements: %{String.t() => SdmapSdk.Element.t()},
          object: (String.t(), String.t() -> Passing.at()),
          access: Interceptions.access()
        }

  @doc """
  What intercepts each method and contract of the map. `object` gives the
  object that a method calls another on (`SdmapReach.Passing.lookup/2`).
  """
  @spec new(
          [Link.t()],
          %{String.t() => SdmapSdk.Element.t()},
          (String.t(), String.t() -> Passing.at())
        ) :: t()
  def new(links, by_id, object) do
    case for(%Link{type: "intercepts"} = l <- links, do: l) do
      [] ->
        %{
          methods: %{},
          contracts: %{},
          offered: %{},
          at_steps: %{},
          callbacks: %{},
          elements: %{},
          object: object,
          access: %{element: fn _id -> nil end, resolve: fn _id -> [] end}
        }

      intercepts ->
        intercepts |> found(links, by_id) |> Map.put(:object, object)
    end
  end

  defp found(intercepts, links, by_id) do
    places = Index.new(by_id, links)
    intercepts_to = Enum.group_by(intercepts, & &1.to)

    access = %{
      element: &Map.get(by_id, &1),
      intercepts_to: &Map.get(intercepts_to, &1, []),
      represented_by: &Map.get(places.represented_by, &1, []),
      resolve: &Index.interceptors(places, &1)
    }

    at =
      for id <- Map.keys(places.methods) ++ Map.keys(places.objects),
          do: {id, Index.interceptors(places, id)}

    entries = for {_id, links} <- at, l <- links, uniq: true, do: l
    entries = Map.new(entries, &{&1, entry(&1, by_id, access)})
    methods = Map.new(at, fn {id, links} -> {id, Enum.map(links, &entries[&1])} end)

    contracts =
      for l <- intercepts,
          match?(%{type: t} when t in @contracts, by_id[l.to]),
          l.attributes["side"] == "in",
          entry = entry(l, by_id, access),
          reduce: %{},
          do: (acc -> Map.update(acc, l.to, [entry], &[entry | &1]))

    offered =
      for %Link{type: t, from: f, to: c} <- links,
          t in @offering,
          Map.has_key?(contracts, c),
          reduce: %{},
          do: (acc -> Map.update(acc, f, [c], &[c | &1]))

    callbacks = Aspects.callbacks(by_id, links)
    stepped = Enum.filter(links, &(&1.type in ~w(intercepts calls)))

    %{
      methods: methods,
      contracts: contracts,
      offered: offered,
      at_steps: Sequence.at_steps(Map.values(by_id), stepped, callbacks),
      callbacks: callbacks,
      elements: by_id,
      access: access
    }
  end

  @doc "An `intercepts` link with what intercepts its code, as an entry."
  @spec entry(Link.t(), %{String.t() => SdmapSdk.Element.t()}, Interceptions.access()) ::
          Aspects.entry()
  def entry(link, by_id, access),
    do: link |> Interceptions.nested(access) |> Aspects.entry(by_id)

  @doc "What intercepts every step of the method `caller` that calls `callee`."
  @spec round(t(), String.t() | nil, String.t()) :: [Link.t()]
  def round(index, caller, callee),
    do: with(%{round: round} <- index.at_steps[caller], do: round[callee]) || []

  @doc """
  What a call of `callee` from the method `caller` (nil for code outside the
  map) passes (`SdmapReach.Passing.passes/4`): a call on the same object does
  not pass a proxy. With the key of a `class`, the call is one on an object
  of that class.
  """
  @spec passed(
          t(),
          String.t(),
          String.t() | nil,
          SdmapSdk.Element.t() | nil,
          String.t() | nil
        ) :: [Aspects.entry()]
  def passed(index, callee, callee_class, caller, class \\ nil) do
    at = caller && index.object.(caller.id, callee)
    at = if class, do: Passing.on(at, [class]), else: at
    caller_class = caller && caller.parent

    index.methods
    |> Map.get(callee, [])
    |> Enum.flat_map(fn entry ->
      case Passing.passes(entry.link, at, caller_class, callee_class) do
        :yes -> [entry]
        :maybe -> [Aspects.possible(entry)]
        :no -> []
      end
    end)
  end

  @doc """
  What a call of `callee` runs (see `passed/5`), if something intercepts it:
  the ids of the callee and of the code that intercepts it, each with whether
  it runs, without what never does; else `nil`. Where the call tells which callbacks
  run (`saves`), they are among these, and the callee counts without its own.
  """
  @spec running(t(), String.t(), String.t() | nil, SdmapSdk.Element.t() | nil) ::
          [SdmapReach.Effects.code()] | nil
  def running(index, callee, callee_class, caller) do
    round = if caller, do: round(index, caller.id, callee), else: []
    round = Enum.map(round, &entry(&1, index.elements, index.access))
    own = caller && at_call(index.callbacks[{caller.id, callee}])

    case round ++ passed(index, callee, callee_class, caller) do
      [] when own == nil ->
        nil

      entries ->
        {codes, place} = Aspects.codes(entries)

        cond do
          place == :never -> codes
          own == nil -> [{callee, place} | codes]
          true -> [{{:own, callee}, place} | codes] ++ called_back(own, place)
        end
    end
  end

  # Those of a method with code run at its steps.
  defp at_call(callbacks),
    do: if(Enum.all?(callbacks || [], &(&1.nodes == [])), do: callbacks)

  defp called_back(callbacks, place) do
    for %{before: before, after: later, runs: runs} <- callbacks,
        entry <- before ++ later,
        runs = if(place == :always, do: runs, else: place),
        code <- [entry] |> Aspects.codes(runs) |> elem(0),
        do: code
  end

  @doc """
  What runs round a method that is called from outside: what intercepts it and the
  contracts it offers.
  """
  @spec own(t(), String.t()) :: [Aspects.entry()]
  def own(index, method_id) do
    contracts = Map.get(index.offered, method_id, [])

    passed(index, method_id, nil, nil) ++
      Enum.flat_map(contracts, &Map.get(index.contracts, &1, []))
  end
end

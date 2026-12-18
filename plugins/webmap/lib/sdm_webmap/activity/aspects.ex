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
  them), and, for the activity of a method, the links to the contracts
  that it offers (`exposes`, `listens`, `handles`) with `side: "in"`.

  Each frame is `[label, kind, detail]`: the label names the code that
  runs (`«concern» name` for an interceptor that a framework provides),
  `kind` is `"framework"` for such an interceptor and `"code"` otherwise,
  and `detail` its phase and the settings of the link, as text. Frames
  are sorted from outside in: by `order` (links without one last), then
  by the id of the code that runs.
  """

  @typedoc "What intercepts methods and contracts, by element id."
  @type t :: %{
          methods: %{String.t() => [entry()]},
          contracts: %{String.t() => [entry()]},
          offered: %{String.t() => [String.t()]}
        }

  @typedoc "One frame, with what sorts it and how it is attached."
  @type entry :: {{integer(), String.t()}, String.t() | nil, list()}

  @offering ~w(exposes listens handles)
  @contracts ~w(operation channel dataset trigger)

  @doc "What intercepts each method and contract of the map."
  @spec index([SdmSdk.Link.t()], %{String.t() => SdmSdk.Element.t()}) :: t()
  def index(links, by_id) do
    intercepts = for %SdmSdk.Link{type: "intercepts"} = l <- links, do: l

    if intercepts == [] do
      %{methods: %{}, contracts: %{}, offered: %{}}
    else
      build(intercepts, links, by_id)
    end
  end

  defp build(intercepts, links, by_id) do
    represents =
      for %SdmSdk.Link{type: "represents", from: f, to: t} <- links,
          reduce: %{},
          do: (acc -> Map.update(acc, f, [t], &[t | &1]))

    children =
      by_id
      |> Map.values()
      |> Enum.reject(&is_nil(&1.parent))
      |> Enum.group_by(& &1.parent, & &1.id)

    {to_contracts, to_code} =
      Enum.split_with(intercepts, fn l ->
        match?(%{type: t} when t in @contracts, by_id[l.to])
      end)

    methods =
      for l <- to_code,
          entry = entry(l, by_id),
          m <- methods_in(l.to, by_id, children, represents),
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

    %{methods: methods, contracts: contracts, offered: offered}
  end

  # The methods within an element: itself if it is one, else those below
  # it and below what it represents.
  defp methods_in(id, by_id, children, represents) do
    walk([id], by_id, children, represents, MapSet.new(), [])
  end

  defp walk([], _by_id, _children, _represents, _seen, acc), do: acc

  defp walk([id | rest], by_id, children, represents, seen, acc) do
    if MapSet.member?(seen, id) do
      walk(rest, by_id, children, represents, seen, acc)
    else
      seen = MapSet.put(seen, id)
      next = Map.get(children, id, []) ++ Map.get(represents, id, [])
      acc = if match?(%{type: "method"}, by_id[id]), do: [id | acc], else: acc
      walk(next ++ rest, by_id, children, represents, seen, acc)
    end
  end

  defp entry(%SdmSdk.Link{from: from, attributes: a}, by_id) do
    code = by_id[from]
    framework? = match?(%{type: "component", key: "aspect " <> _}, code)

    label =
      case code do
        %{type: "method"} = m -> method_label(m, by_id)
        %{attributes: %{"aspect" => %{"concerns" => [c | _]}}} when framework? -> "«#{c}»"
        %{name: name} -> name
        nil -> "?"
      end

    detail = [a["phase"] || "around" | settings(a)] |> Enum.join(" · ")

    {{a["order"] || 1_000_000_000, from}, a["mechanism"],
     [label, (framework? && "framework") || "code", detail]}
  end

  defp method_label(%{name: name, parent: parent}, by_id) do
    method = name |> String.split("(") |> hd()

    case by_id[parent] do
      %{name: class} -> class <> "." <> method
      _ -> method
    end
  end

  # The settings of a link: its pattern, and the values of the attributes
  # named after a framework or concern, in the order of their names.
  @known ~w(phase mechanism binding side event order global heuristic pattern)
  defp settings(a) do
    pattern = if a["pattern"], do: [a["pattern"]], else: []

    named =
      for {k, v} <- Enum.sort(a), k not in @known, is_map(v), {sk, sv} <- Enum.sort(v) do
        if sv == true, do: sk, else: "#{sk} #{value(sv)}"
      end

    pattern ++ named
  end

  defp value(v) when is_binary(v), do: v
  defp value(v) when is_list(v), do: Enum.map_join(v, ", ", &value/1)
  defp value(v), do: inspect(v)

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
  outermost first. A call from the same class does not pass a proxy, so
  frames attached by `mechanism: "proxy"` are left out there.
  """
  @spec call(t(), String.t(), String.t() | nil, String.t() | nil) :: [list()]
  def call(index, callee, callee_class, caller_class) do
    same? = callee_class != nil and callee_class == caller_class

    index.methods
    |> Map.get(callee, [])
    |> Enum.reject(fn {_, mechanism, _} -> same? and mechanism == "proxy" end)
    |> frames()
  end

  defp frames(entries) do
    entries
    |> Enum.uniq_by(fn {{_, from}, _, json} -> {from, json} end)
    |> Enum.sort()
    |> Enum.map(fn {_, _, json} -> json end)
  end
end

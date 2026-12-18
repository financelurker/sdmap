# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmUml.Aspects do
  @moduledoc """
  The frames that cross-cutting behaviour draws around a method or a
  call (see the specification's "Cross-cutting behaviour"), the same in
  every diagram: the activities and sequences of the web map and the
  Mermaid sequence diagrams (`SdmUml.Sequence`).

  `entry/2` describes one `intercepts` link; `frames/1` turns the entries
  that apply at one place into frames, from the outside in, as
  `SdmSdk.Aspect.Index.outside_in/1` sorts their links: by `stage`, then
  by `order` (links without one last), then by the link.

  A frame has a label, which names the code that runs (`«concern»` for an
  interceptor that a framework provides, `Class.method` for code), a
  kind (`"framework"` or `"code"`) and a detail: its phase and the
  settings of the link, such as `around · propagation requires_new`.

  Methods of one class that intercept the same place with the same stage,
  mechanism and pattern (such as `preHandle` and `afterCompletion` of a
  `HandlerInterceptor`) make one frame, named after the class, whose
  detail lists each method with its phase, in the order the phases run.
  """

  alias SdmSdk.Aspect.Index
  alias SdmSdk.Link

  @typedoc """
  One `intercepts` link as a frame: the link, the class (id and name) and
  method name of the code that runs, if it is a method, and the frame as
  `[label, kind, detail]`.
  """
  @type entry :: %{
          link: Link.t(),
          class: {String.t(), String.t()} | nil,
          method: String.t() | nil,
          json: [String.t()]
        }

  @typedoc "A frame: `[label, kind, detail]` and the entries it stands for."
  @type frame :: %{json: [String.t()], entries: [entry()]}

  @doc "An `intercepts` link as an entry, with the elements of the map by id."
  @spec entry(Link.t(), %{String.t() => SdmSdk.Element.t()}) :: entry()
  def entry(%Link{from: from, attributes: a} = link, by_id) do
    code = by_id[from]
    framework? = framework?(code)

    {label, class, method} =
      case code do
        %{type: "method"} = m ->
          method_label(m, by_id)

        %{attributes: %{"aspect" => %{"concerns" => [c | _]}}} when framework? ->
          {"«#{c}»", nil, nil}

        %{name: name} ->
          {name, nil, nil}

        nil ->
          {"?", nil, nil}
      end

    detail = [phase(a) | settings(a)] |> Enum.join(" · ")
    json = [label, (framework? && "framework") || "code", detail]
    %{link: link, class: class, method: method, json: json}
  end

  @doc "Whether an element is an interceptor that a framework provides."
  @spec framework?(SdmSdk.Element.t() | nil) :: boolean()
  def framework?(code), do: match?(%{type: "component", key: "aspect " <> _}, code)

  @doc "The phase of an `intercepts` link, `around` if it names none."
  @spec phase(map()) :: String.t()
  def phase(attributes), do: attributes["phase"] || "around"

  defp method_label(%{name: name, parent: parent}, by_id) do
    method = name |> String.split("(") |> hd()

    case by_id[parent] do
      %{name: class} -> {class <> "." <> method, {parent, class}, method}
      _ -> {method, nil, nil}
    end
  end

  # The settings of a link: its pattern, and the values of the attributes
  # named after a framework or concern, in the order of their names.
  @known ~w(phase mechanism binding side event order global heuristic pattern scope stage)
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
  The frames of the entries that apply at one place, from the outside in.
  An entry that repeats the code and frame of another is left out.
  """
  @spec frames([entry()]) :: [frame()]
  def frames(entries) do
    by_link = Map.new(entries, &{&1.link, &1})

    by_link
    |> Map.keys()
    |> Index.outside_in()
    |> Enum.map(&by_link[&1])
    |> Enum.uniq_by(&{&1.link.from, &1.json})
    |> merge()
  end

  # Methods of one class that intercept the same place alike become one
  # frame, where the first of them is.
  defp merge(entries) do
    groups = Enum.group_by(entries, &group/1)

    entries
    |> Enum.uniq_by(&group/1)
    |> Enum.map(fn first ->
      case groups[group(first)] do
        [only] -> %{json: only.json, entries: [only]}
        all -> merged(first, all)
      end
    end)
  end

  defp group(%{class: nil} = entry), do: entry

  defp group(%{class: class, link: %{to: to, attributes: a} = link}),
    do: {class, Index.stage(link), a["mechanism"], a["pattern"], to}

  # The phases of a merged frame in the order they run.
  @phases %{
    "before" => 0,
    "around" => 1,
    "after_returning" => 2,
    "after_throwing" => 3,
    "after" => 4
  }

  defp merged(%{class: {_, class}, json: [_, kind, _], link: %{attributes: a}}, all) do
    all = Enum.sort_by(all, &{Map.get(@phases, phase(&1.link.attributes), 9), &1.json})
    phases = Enum.map(all, &"#{&1.method} #{phase(&1.link.attributes)}")
    %{json: [class, kind, Enum.join(phases ++ settings(a), " · ")], entries: all}
  end

  @doc "Whether a phase runs before the code it intercepts, or around it."
  @spec before?(Link.t()) :: boolean()
  def before?(%Link{attributes: a}), do: phase(a) in ["before", "around"]
end

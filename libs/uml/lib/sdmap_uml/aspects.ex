# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapUml.Aspects do
  @moduledoc """
  How diagrams show cross-cutting behaviour round a method or a call (see the
  specification's "Cross-cutting behaviour"), the same in every diagram: the
  activities and sequences of the web map and the Mermaid sequence diagrams
  (`SdmapUml.Sequence`).

  `entry/2` describes one `intercepts` link; `placed/1` says what the entries at
  one place are there, from the outside in, as
  `SdmapSdk.Aspect.Index.outside_in/1` sorts their links:

  - Code whose flow the map knows (a method, or an interceptor that a
    framework provides for one type, such as the validation of a class) is a
    step before or after the place (`side/1`), or goes round it.
  - Anything else, such as the transactions of a framework, and code that never
    runs, is a text at the place: `also: Transactions (propagation
    requires_new)`. Of several, those that run on an event stand below a line
    with it, such as `also possible on persist:`, a line for each.
  - Where nothing tells the order of several
    (`SdmapSdk.Aspect.Index.among/2`), that text says so: `order not known
    among 2`. Of the handlers of an error each says that only one runs: `one of
    3`.

  An entry has a label (`AuditAspect.log`, `Validation of Order`), a kind
  (`"framework"`, `"code"` or `"callbacks"`) and a note (`note/1`): that code
  runs only on a failure or may keep the place from running, and the classes
  that it holds for if these are not all (`objects/1`). Where only the run
  decides whether code intercepts (a `heuristic` link), or code outside it may
  not go on, the label says so: `AuditAspect.check (possible)`; behind code that
  never goes on, `AuditAspect.check (never runs)`. `mark/1` says the same of the
  place itself.

  Methods of one class that intercept the same place alike run as `placed/1`
  sorts them: what goes round it outside, then before, after, and only after a
  return or a failure.

  Code that intercepts may be intercepted itself: with what
  `SdmapReach.Interceptions.nested/2` gives for the link, the entry has that
  in `round`.

  **Callbacks.** Where a method reads or writes data through the life of
  entity objects (a `reads` or `writes` link with `lifecycle`), callbacks run
  (rule 8 of the specification's "Following a chain",
  `SdmapSdk.Aspect.Index.lifecycle/2`): `callbacks/3` gives them by method.
  """

  alias SdmapReach.{Interceptions, Saves}
  alias SdmapSdk.Aspect.Index
  alias SdmapSdk.Link

  @typedoc """
  One `intercepts` link: the class (id and name) of the code that runs, if it is
  a method, where that code runs, on which events if it is a callback, and what
  else is known of when,
  whether the map knows its flow, whether it runs, and what intercepts it, from
  the outside in.
  """
  @type entry :: %{
          link: Link.t(),
          label: String.t(),
          kind: String.t(),
          class: {String.t(), String.t()} | nil,
          side: :before | :round | :after,
          on: [String.t(), ...] | nil,
          among: Index.among() | nil,
          flow: boolean(),
          runs: Index.runs(),
          round: [entry()]
        }

  @typedoc "What runs at a place, in order (see `items/1`)."
  @type item :: :place | {:step, entry()} | {:round, entry(), [item()]}

  @typedoc """
  What the entries at one place are there: the steps and what goes round it,
  outermost first, and the text at the place.
  """
  @type placed :: {[entry()], String.t() | nil}

  @doc """
  An `intercepts` link, alone or with what intercepts its code, as an
  entry, with the elements of the map by id.
  """
  @spec entry(Link.t() | Interceptions.nested(), %{String.t() => SdmapSdk.Element.t()}) ::
          entry()
  def entry(%Link{} = link, by_id), do: entry({link, []}, by_id)

  def entry({%Link{from: from, attributes: a} = link, nested}, by_id) do
    code = by_id[from]
    runs = if SdmapReach.unsure?(link), do: :possible, else: :always

    {label, class} =
      case code do
        %{type: "function"} = m -> method_label(m, by_id)
        %{name: name} -> {name, nil}
        nil -> {"?", nil}
      end

    %{
      link: link,
      label: label <> mark(runs),
      kind: (framework?(code) && "framework") || "code",
      class: class,
      side: side(a),
      on: nil,
      among: nil,
      flow: flow?(code),
      runs: runs,
      round: round(nested, by_id)
    }
  end

  defp flow?(%{type: "function"}), do: true
  defp flow?(code), do: for_one?(code)

  @doc "Whether an element is an interceptor that a framework provides for one type."
  @spec for_one?(SdmapSdk.Element.t() | nil) :: boolean()
  def for_one?(%{attributes: %{"aspect" => %{"of" => _}}} = code), do: framework?(code)
  def for_one?(_code), do: false

  defp round(nested, by_id) do
    by_link = Map.new(nested, &{elem(&1, 0), entry(&1, by_id)})
    {runs, _place} = by_link |> Map.keys() |> Index.runs()
    for {link, runs} <- runs, runs != :never, do: behind(by_link[link], runs)
  end

  @doc """
  The ids of the code of the entries at one place, and of what runs round it, each
  with whether it runs, without what never does; then whether the place itself
  runs.
  """
  @spec codes([entry()], Index.runs()) :: {[{String.t(), Index.runs()}], Index.runs()}
  def codes(entries, outer \\ :always) do
    by_link = Map.new(entries, &{&1.link, &1})
    {ran, place} = by_link |> Map.keys() |> Index.runs()

    codes =
      for {link, runs} <- ran, runs != :never do
        runs = if outer == :always, do: runs, else: outer
        {round, own} = codes(by_link[link].round, runs)
        runs = if own == :always, do: runs, else: own
        if runs == :never, do: round, else: [{link.from, runs} | round]
      end

    {Enum.concat(codes), place}
  end

  @doc """
  What a diagram adds to the name of something that does not surely run, or only
  then (`SdmapReach.Words.received/1`).

      iex> SdmapUml.Aspects.mark(:possible, ["after commit"])
      " (possible, after commit)"
  """
  @spec mark(Index.runs(), [String.t()]) :: String.t()
  def mark(runs, received \\ [])
  def mark(:always, []), do: ""
  def mark(:always, received), do: " (#{Enum.join(received, ", ")})"
  def mark(:possible, received), do: mark(:always, ["possible" | received])
  def mark(:never, received), do: mark(:always, ["never runs" | received])

  @doc "The same for an entry: that one of two callbacks runs, its note says (`note/1`)."
  @spec said(entry()) :: String.t()
  def said(%{runs: :possible, among: {:one_of, _}, link: %{attributes: %{"either" => true}}}),
    do: ""

  def said(%{runs: runs}), do: mark(runs)

  @doc "What a diagram says beside code that intercepts, or `nil`."
  @spec note(entry()) :: String.t() | nil
  def note(%{link: %{attributes: a} = link, on: on, among: among}) do
    on = if on, do: Enum.join(on, ", ")

    case Enum.reject([on, failure(link), one_of(among), proceeds(a), objects(a)], &is_nil/1) do
      [] -> nil
      parts -> Enum.join(parts, " · ")
    end
  end

  defp failure(link), do: if(Index.on_failure?(link), do: "if the call fails")

  defp one_of({:one_of, _} = among), do: Index.among_text(among)
  defp one_of(_among), do: nil

  defp proceeds(%{"proceeds" => "never"}), do: "never proceeds"
  defp proceeds(%{"proceeds" => "possible"}), do: "may not proceed"
  defp proceeds(_attributes), do: nil

  @doc "Whether the code of an entry runs where its place is reached: not always if only a failure runs it."
  @spec reached(entry()) :: Index.runs()
  def reached(%{link: link, runs: :always}),
    do: if(Index.on_failure?(link), do: :possible, else: :always)

  def reached(%{runs: runs}), do: runs

  @doc "The entry as one that may run or not."
  @spec possible(entry()) :: entry()
  def possible(%{link: link} = entry) do
    link = %{link | attributes: Map.put(link.attributes, "heuristic", true)}
    marked(%{entry | link: link}, :possible)
  end

  # An entry behind the others of its place, and what runs round its code as
  # sure as that. Code that runs only on a failure says so with its phase.
  defp behind(%{round: round} = entry, runs) do
    {_runs, own} = round |> Enum.map(& &1.link) |> Index.runs()
    unsure? = own != :always or entry.runs != :always
    runs = if runs == :always and unsure?, do: :possible, else: runs
    failing? = runs == :possible and Index.on_failure?(entry.link)

    if runs == entry.runs or failing?,
      do: entry,
      else: marked(%{entry | round: Enum.map(round, &with_code(&1, runs))}, runs)
  end

  # What runs round code that runs so.
  defp with_code(%{runs: :always} = entry, runs) when runs != :always, do: behind(entry, runs)
  defp with_code(entry, _runs), do: entry

  defp marked(entry, runs) do
    label = &(String.replace_suffix(&1, mark(entry.runs), "") <> mark(runs))
    %{entry | runs: runs, label: label.(entry.label)}
  end

  @doc "Whether an element is an interceptor that a framework provides."
  @spec framework?(SdmapSdk.Element.t() | nil) :: boolean()
  def framework?(code), do: match?(%{type: "component", key: "aspect " <> _}, code)

  @doc """
  The type of each interceptor that a framework provides for one type
  (`aspect.of`), such as the validation of a class: where diagrams show it, by
  its id.
  """
  @spec at_types([SdmapSdk.Element.t()]) :: %{String.t() => String.t()}
  def at_types(elements) do
    provided =
      for %{attributes: %{"aspect" => %{"of" => key}}} = e <- elements,
          framework?(e),
          do: {e.id, key |> String.split(" ") |> hd()}

    keys = MapSet.new(provided, &elem(&1, 1))

    types =
      for %{type: "unit", key: key} = e <- Enum.sort_by(elements, & &1.id, :desc),
          key in keys,
          into: %{},
          do: {key, e.id}

    for {id, key} <- provided, type = types[key], into: %{}, do: {id, type}
  end

  defp phase(attributes), do: attributes["phase"] || "around"

  defp side(attributes) do
    case phase(attributes) do
      "before" -> :before
      "around" -> :round
      _ -> :after
    end
  end

  defp method_label(%{name: name, parent: parent}, by_id) do
    method = name |> String.split("(") |> hd()

    case by_id[parent] do
      %{name: class} -> {class <> "." <> method, {parent, class}}
      _ -> {method, nil}
    end
  end

  # The settings of a link: the values of the attributes named after a framework
  # or concern, in the order of their names.
  @known ~w(phase mechanism binding side event order global heuristic pattern proceeds scope
             stage)
  defp settings(a) do
    for {k, v} <- Enum.sort(a), k not in @known, is_map(v), {sk, sv} <- Enum.sort(v) do
      if sv == true, do: sk, else: "#{sk} #{value(sv)}"
    end
  end

  @shown 3

  @doc """
  For an `intercepts` link that holds only for the objects of some classes
  (`scope.objects`), these by their short names, such as
  `on objects of Orders, Invoices`: the first #{@shown} and how many more there
  are. Nil for any other link.
  """
  @spec objects(map()) :: String.t() | nil
  def objects(%{"scope" => %{"objects" => keys}}) do
    names = for key <- Enum.take(keys, @shown), do: key |> String.split(".") |> List.last()
    more = length(keys) - @shown
    names = if more > 0, do: names ++ ["#{more} more"], else: names
    "on objects of " <> Enum.join(names, ", ")
  end

  def objects(_attributes), do: nil

  defp value(v) when is_binary(v), do: v
  defp value(v) when is_list(v), do: Enum.map_join(v, ", ", &value/1)
  defp value(v), do: inspect(v)

  # From the outside in, for methods of one class at one place.
  @phases %{
    "around" => 0,
    "before" => 1,
    "after" => 2,
    "after_returning" => 3,
    "after_throwing" => 4
  }

  @doc """
  What the entries that apply at one place, and the callbacks of an access there,
  are at it. An entry that repeats another is left out.
  """
  @spec placed([entry()], [callbacks()]) :: placed()
  def placed(entries, callbacks \\ []) do
    entries = entries |> in_order() |> among()
    # The callbacks of an access run inside, each side in its order.
    inside = Enum.flat_map(callbacks, &among(&1.before ++ Enum.reverse(&1.after)))

    {steps, texts} =
      Enum.split_with(entries ++ inside, &(&1.flow and &1.runs != :never))

    unordered =
      for %{among: {:unordered, _} = among} <- entries ++ inside, uniq: true, do: among

    text =
      case also(texts) ++ Enum.map(Enum.sort(unordered), &Index.among_text/1) do
        [] -> nil
        parts -> joined(parts)
      end

    {Enum.map_reduce(steps, MapSet.new(), &once/2) |> elem(0), text}
  end

  # The entries at one place, each with how it stands to the others where
  # nothing tells their order.
  defp among(entries) do
    classes = for %{class: {class, _}, link: %{from: id}} <- entries, into: %{}, do: {id, class}
    among = for(e <- entries, e.runs != :never, do: e.link) |> Index.among(&classes[&1])

    for %{link: link} = entry <- entries do
      now = %{entry | among: among[link]}
      %{now | label: String.replace_suffix(entry.label, mark(entry.runs), said(now))}
    end
  end

  # What intercepts the code of an entry and stands outside the entry as well
  # runs round its code there: only once.
  defp once(%{round: round} = entry, outside) do
    code = &{&1.link.from, &1.side}
    round = Enum.reject(round, &(code.(&1) in outside))
    {%{entry | round: round}, MapSet.put(outside, code.(entry))}
  end

  defp also([]), do: []
  defp also([only]), do: ["also: " <> named(only)]

  # What has no event stands in one line. Below, each event has a line, which
  # says once for all of it whether it only may run, and what runs on it a line
  # each.
  defp also(texts) do
    {plain, on} = Enum.split_with(texts, &(&1.on == nil or &1.runs == :never))
    plain = plain |> Enum.map(&named/1) |> Enum.uniq() |> Enum.join(", ")
    groups = Enum.group_by(on, &event/1)

    events =
      for event <- on |> Enum.map(&event/1) |> Enum.uniq() do
        names = groups[event] |> Enum.map(&on_event/1) |> Enum.uniq()
        Enum.join([event <> ":" | names], "\n· ")
      end

    if plain == "", do: events, else: ["also: " <> plain | events]
  end

  defp event(%{on: [event | _], runs: runs} = entry),
    do: if(said(entry) == mark(:always), do: "also #{event}", else: "also #{runs} #{event}")

  defp on_event(%{on: [_event | more], label: label} = entry) do
    label = String.replace_suffix(label, said(entry), "")
    named(%{entry | label: label, on: if(more != [], do: more)})
  end

  # A break in a text of the analyzed code is none between lines.
  defp named(%{label: label, link: %{attributes: a}} = entry) do
    case settings(a) ++ List.wrap(note(entry)) do
      [] -> label
      more -> "#{label} (#{Enum.join(more, ", ")})"
    end
    |> String.replace("\n", " ")
  end

  @doc "The texts at one place as one: below each other if one of them has lines."
  @spec joined([String.t()]) :: String.t()
  def joined(texts) do
    lines? = Enum.any?(texts, &String.contains?(&1, "\n"))
    Enum.join(texts, if(lines?, do: "\n", else: " · "))
  end

  defp in_order(entries) do
    by_link = Map.new(entries, &{&1.link, &1})
    {runs, _place} = by_link |> Map.keys() |> Index.runs()

    entries =
      runs
      |> Enum.map(fn {link, runs} -> behind(by_link[link], runs) end)
      |> Enum.uniq_by(&{&1.link.from, &1.label, &1.side, note(&1)})

    alike = Enum.group_by(entries, &group/1)

    entries
    |> Enum.uniq_by(&group/1)
    |> Enum.flat_map(fn first ->
      Enum.sort_by(alike[group(first)], &{@phases[phase(&1.link.attributes)], &1.label})
    end)
  end

  defp group(%{class: nil, link: link}), do: link

  defp group(%{class: class, link: %{attributes: a} = link}),
    do: {class, Index.stage(link), a["order"]}

  @doc """
  The steps of `placed/2` in the order they run, `:place` for the place itself:
  code round it has what runs inside.
  """
  @spec items([entry()]) :: [item()]
  def items(steps), do: List.foldr(steps, [:place], &round_place/2)

  defp round_place(%{side: :round} = entry, inner), do: whole(entry, {:round, entry, inner})
  defp round_place(%{side: :before} = entry, inner), do: whole(entry, {:step, entry}) ++ inner
  defp round_place(%{side: :after} = entry, inner), do: inner ++ whole(entry, {:step, entry})

  # Code with what intercepts it.
  defp whole(%{round: round}, item) do
    {steps, _also} = placed(round)
    List.foldr(steps, [item], &round_place/2)
  end

  @typedoc """
  The callbacks that run for an access through the life of entity objects: the
  class names of the entities that it names (sorted), the entries of those that
  run before and after it, each in the order they run, the steps of the
  method that make the access (`nodes`), if the map has its code, and whether it
  makes the access at all (`runs`). Where several
  steps make the access with several events, the map does not say which makes
  which, so at each the callbacks are only possible. A diagram has them at
  these steps, else at the calls of the method, such as that of a
  repository that a framework implements.
  """
  @type callbacks :: %{
          entities: [String.t()],
          before: [entry()],
          after: [entry()],
          nodes: [non_neg_integer()],
          runs: Index.runs(),
          access: Link.t(),
          losable?: boolean()
        }

  @doc """
  The callbacks of the accesses (`reads` and `writes` links with `lifecycle`)
  among `links`, by the id of the method that accesses, each once, sorted, and
  by the ids of the caller and the method where the call tells which run (`saves`),
  or that they only may (`persists`).
  Methods without any are left out. What is written later runs all its callbacks
  after the access, which say when. `access` reads the map for
  `SdmapSdk.Aspect.Index.lifecycle/2`; without it, `links` and the
  elements `by_id` are the whole map. The elements of the callbacks, and
  the classes of callback methods, must be among `by_id` for their names.
  """
  @spec callbacks(%{String.t() => SdmapSdk.Element.t()}, [Link.t()], Index.access() | nil) :: %{
          (String.t() | {String.t(), String.t()}) => [callbacks()]
        }
  def callbacks(by_id, links, access \\ nil) do
    {_elements, apart, saving} = Saves.apart([], links)

    accesses =
      for %Link{type: t, attributes: %{"lifecycle" => [_ | _]}} = l <- apart,
          t in ["reads", "writes"],
          do: l

    if accesses == [] do
      %{}
    else
      access = access || access(by_id, links)

      for(l <- accesses, c = called_back(access, l, by_id), do: {l.from, c})
      |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
      |> Map.new(fn {id, found} ->
        {id,
         found
         |> Enum.sort_by(&{names(&1), &1.runs})
         |> Enum.uniq_by(&Map.drop(&1, [:runs, :access]))}
      end)
      |> at_calls(apart, saving)
    end
  end

  defp at_calls(callbacks, links, saving) do
    for %Link{type: "calls", from: from, to: to} = link <- links,
        id = Map.get(saving, to, to),
        id != to or SdmapReach.unstored?(link),
        is_map_key(callbacks, id),
        run = Map.get(callbacks, to, []),
        into: Map.drop(callbacks, Map.keys(saving)),
        do: {{from, id}, if(SdmapReach.unstored?(link), do: unstored(run), else: run)}
  end

  @doc "The `callbacks/3` of a method, where `caller` calls it, if that is not nil."
  @spec at_call(
          %{(String.t() | {String.t(), String.t()}) => [callbacks()]},
          SdmapSdk.Element.t() | nil,
          String.t()
        ) :: [callbacks()]
  def at_call(callbacks, caller, id),
    do: callbacks[caller && {caller.id, id}] || Map.get(callbacks, id, [])

  defp names(%{entities: entities, before: before, after: later, nodes: nodes}),
    do:
      {entities, for(entries <- [before, later], do: for(e <- entries, do: {e.label, e.on})),
       nodes}

  @doc "The callbacks of one method by the number of the node in its `control_flow`."
  @spec by_node([callbacks()]) :: %{non_neg_integer() => [callbacks()]}
  def by_node(callbacks) do
    pairs = for %{nodes: nodes} = c <- callbacks, i <- nodes, do: {i, c}
    Enum.group_by(pairs, &elem(&1, 0), &elem(&1, 1))
  end

  @doc "How `SdmapSdk.Aspect.Index` reads a map in memory."
  @spec access(%{String.t() => SdmapSdk.Element.t()}, [Link.t()]) :: Index.access()
  def access(by_id, links) do
    intercepts = Enum.group_by(for(%Link{type: "intercepts"} = l <- links, do: l), & &1.to)

    represented_by =
      Enum.group_by(for(%Link{type: "represents"} = l <- links, do: l), & &1.to, & &1.from)

    mapped_by = Enum.group_by(for(%Link{type: "maps"} = l <- links, do: l), & &1.to, & &1.from)

    %{
      element: &Map.get(by_id, &1),
      intercepts_to: &Map.get(intercepts, &1, []),
      represented_by: &Map.get(represented_by, &1, []),
      mapped_by: &Map.get(mapped_by, &1, [])
    }
  end

  defp called_back(access, %Link{attributes: %{"lifecycle" => lifecycle} = a} = link, by_id) do
    case Index.lifecycle(access, link) do
      {[], []} ->
        nil

      {before, later} ->
        events = for %{"entity" => e, "events" => es} <- lifecycle, into: %{}, do: {e, es}
        nodes = Map.get(a, "nodes", [])
        first = if SdmapReach.deferred(link), do: :after, else: :before
        callback = &(&1 |> callback(&2, link, events, access, by_id) |> unsure(nodes, events))

        frame = %{
          entities: events |> Map.keys() |> Enum.sort(),
          before: Enum.map(before, &callback.(&1, first)),
          after: Enum.map(later, &callback.(&1, :after)),
          nodes: nodes,
          runs: SdmapReach.runs(link),
          access: link,
          losable?: SdmapReach.losable?(link, by_id[link.to])
        }

        if SdmapReach.unstored?(link), do: hd(unstored([frame])), else: frame
    end
  end

  defp callback(link, side, read_or_write, events, access, by_id) do
    entry = link |> Interceptions.nested(access) |> entry(by_id)
    kind = if entry.kind == "code", do: "callbacks", else: entry.kind
    %{entry | side: side, kind: kind, on: on(link, by_id, events, read_or_write)}
  end

  # The map does not say which step of several makes which event.
  defp unsure(entry, [_, _ | _], events) do
    if events |> Map.values() |> Enum.concat() |> Enum.uniq() |> length() > 1,
      do: marked(entry, :possible),
      else: entry
  end

  defp unsure(entry, _nodes, _events), do: entry

  # Those of what may get lost in a transaction that only reads are only possible.
  defp unstored(callbacks) do
    for %{losable?: losable?, before: before, after: later} = c <- callbacks do
      if losable?,
        do: %{
          c
          | runs: :possible,
            before: Enum.map(before, &may/1),
            after: Enum.map(later, &may/1)
        },
        else: c
    end
  end

  defp may(%{runs: :always} = entry), do: marked(entry, :possible)
  defp may(entry), do: entry

  # The events of an access at which a callback runs, and when.
  defp on(%Link{to: to, attributes: a}, by_id, events, access) do
    own = with %{key: key} <- by_id[to], do: events[key]
    called = List.wrap(a["event"])
    on = Enum.filter(own || called, &(called == [] or &1 in called))
    either = if phase(a) == "around", do: "before or after"

    ["on " <> Enum.join(on, ", "), either, SdmapReach.deferred(access)]
    |> Enum.reject(&is_nil/1)
  end

  @doc "Whether a phase runs before the code it intercepts, or around it."
  @spec before?(Link.t()) :: boolean()
  def before?(%Link{attributes: a}), do: phase(a) in ["before", "around"]
end

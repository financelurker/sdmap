# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmCli.Query.Impact do
  @moduledoc """
  The answers of `sdm query impact` and `sdm query path` as text and as
  JSON (see `SdmCore.Query.impact/4` and `SdmCore.Query.path/5`).

  `impact` gives two flat lists: the `upstream triggers`, each with the
  method that receives it (`via`), and the `downstream effects`, each
  with the methods that make it and, if it lies behind a request, a
  message or written data, the contract it comes `after`. For a class, a
  data type or a table, an `information` section follows if the map has
  any: the interactions that carry it and the parts of the user interface
  that present it, with the fields they name. A last line starting with
  `#` sums up the answer.

  `path` gives a tree: effects on the way, decisions (`◇`) with the
  branch they need and their side exits, loops (`↻`) and the target. A
  decision is numbered (`c1`, `c2`, …, in the order of the output) and its
  condition is cut to #{40} characters in the tree; the `conditions`
  section at the end gives each one in full, with its method and line.

  With colors on, the text marks headings, link types, decisions and the
  target with ANSI colors; without, the bytes are the same as before.
  The JSON answers never hold colors. The JSON answer of `path` holds the
  tree: items with a `kind` (`effect`, `call`, `handler`, `decision`,
  `loop`, `must`, `crossing`, `target`, `catch`, `cut`), decisions by
  their number, and the list of `conditions`.
  """

  alias SdmCli.Query
  alias SdmCore.Query.Flow
  alias SdmSdk.Element

  @tree_condition 40

  @typedoc "Names a method for people, such as `OrderService.place`."
  @type label :: (Element.t() -> String.t())

  ## Text

  @doc """
  The text of an answer of `impact`, cut to `limit` items in each
  section; `color`: whether to use ANSI colors.
  """
  @spec impact_text(map(), label(), pos_integer(), boolean()) :: [String.t()]
  def impact_text(result, label, limit, color \\ false) do
    st = state(label, color)

    up =
      case result.upstream do
        [] -> ["  (none in the map)"]
        triggers -> Enum.map(Enum.take(triggers, limit), &trigger_line(&1, st))
      end

    down =
      case result.downstream do
        [] -> ["  (none)"]
        effects -> Enum.map(Enum.take(effects, limit), &effect_entry(&1, st))
      end

    [paint(st, :heading, "upstream triggers")] ++
      up ++
      more_line(length(result.upstream), limit, "  ") ++
      ["", paint(st, :heading, "downstream effects")] ++
      down ++
      more_line(length(result.downstream), limit, "  ") ++
      information_lines(Map.get(result, :information, []), limit, st) ++
      [paint(st, :dim, "# " <> impact_summary(result))]
  end

  # Where the data meets a human: only when there is something to say.
  defp information_lines([], _limit, _st), do: []

  defp information_lines(entries, limit, st) do
    ["", paint(st, :heading, "information")] ++
      Enum.map(Enum.take(entries, limit), &information_line(&1, st)) ++
      more_line(length(entries), limit, "  ")
  end

  defp information_line(%{link: link, element: element, class: class}, st) do
    verb = if link.type == "carries", do: "carried by", else: "presented by"

    notes =
      [fields(link), if(link.attributes["heuristic"] == true, do: "(heuristic)")]
      |> Enum.reject(&(&1 in [nil, ""]))
      |> Enum.map(&paint(st, :dim, &1))

    Enum.join(
      ["  #{Query.text(class.name)}: #{verb} #{element.type} #{name(element, st)}" | notes],
      "\t"
    )
  end

  # The fields a `carries` or `presents` link names, by role.
  defp fields(link) do
    for role <- ~w(input output shows edits errors),
        value = link.attributes[role],
        is_list(value) do
      case value do
        [] -> "#{role}: all"
        paths -> "#{role}: " <> Enum.map_join(paths, ", ", &Query.text/1)
      end
    end
    |> Enum.join("; ")
  end

  defp trigger_line(%{self: true} = t, st) do
    note =
      if t.called,
        do: "(the element itself; code of this map also uses it)",
        else: "(the element itself; no code of this map uses it)"

    "  #{contract(t.entry)}\t#{paint(st, :dim, note)}"
  end

  defp trigger_line(t, st),
    do: "  #{contract(t.entry)}\t#{paint(st, :dim, "via " <> methods(t.via, st))}"

  defp effect_entry(e, st) do
    notes =
      [
        "via " <> methods(e.via, st),
        if(e.through, do: "after " <> contract(e.through)),
        if(e.possible, do: "(possible)")
      ]
      |> Enum.reject(&is_nil/1)
      |> Enum.map(&paint(st, :dim, &1))

    Enum.join(["  " <> effect_text(e, st) | notes], "\t")
  end

  # The methods of an item, at most #{3} by name.
  defp methods(methods, st) do
    {shown, rest} = Enum.split(methods, 3)
    names = Enum.map_join(shown, ", ", st.label)
    if rest == [], do: names, else: "#{names} and #{length(rest)} more"
  end

  @doc "The text of an answer of `path`; no lines if there is no path."
  @spec path_text(map(), label(), pos_integer(), boolean()) :: [String.t()]
  def path_text(result, label, limit, color \\ false)
  def path_text(%{paths: []}, _label, _limit, _color), do: []

  def path_text(result, label, limit, color) do
    st = state(label, color)
    header = paint(st, :heading, "path") <> "\t#{name(result.from, st)} → #{name(result.to, st)}"
    single? = length(result.paths) == 1

    {lines, st} =
      result.paths
      |> Enum.take(limit)
      |> Enum.flat_map_reduce(st, fn p, st ->
        {lines, st} = path_lines(p.items, "  ", st)
        from = Map.get(p, :from, result.from)

        cond do
          single? and from.id == result.from.id -> {lines, st}
          p.handler == nil -> {["  from #{name(from, st)}" | indent(lines)], st}
          true -> {["  #{p.handler.link.type} #{label.(p.handler.element)}" | indent(lines)], st}
        end
      end)

    more = more_line(length(result.paths), limit, "  ")
    exits = exit_lines(result.paths, st)

    [header] ++
      lines ++
      more ++ exits ++ conditions_lines(st) ++ [paint(st, :dim, "# " <> path_summary(result, st))]
  end

  defp indent(lines), do: Enum.map(lines, &("  " <> &1))

  defp state(label, color), do: %{label: label, color: color, ids: %{}, order: []}

  # ANSI colors, only the 16 standard ones, so that the terminal's own
  # scheme decides the shades: headings bold, writes red, reads blue,
  # requests and messages magenta, decisions and loops yellow, the target
  # green, notes dim. Text from the map is escaped before (`Query.text/1`),
  # so it cannot hold escapes of its own.
  @styles %{
    heading: "\e[1m",
    writes: "\e[31m",
    reads: "\e[34m",
    sends: "\e[35m",
    decision: "\e[33m",
    target: "\e[32m",
    dim: "\e[2m"
  }

  defp paint(%{color: true}, style, text), do: @styles[style] <> text <> "\e[0m"
  defp paint(_st, _style, text), do: text

  defp link_style("writes"), do: :writes
  defp link_style("reads"), do: :reads
  defp link_style(_type), do: :sends

  defp pad(text, width), do: String.pad_trailing(text, width)

  defp more_line(total, limit, prefix) when total > limit,
    do: ["#{prefix}… #{total - limit} more; raise --limit for more"]

  defp more_line(_total, _limit, _prefix), do: []

  ## Downstream

  # The items with calls replaced by what happens in them, each with the
  # notes of the calls it came through.
  defp flatten(items, flags) do
    Enum.flat_map(items, fn
      %{kind: :call} = c ->
        flatten(c.items, %{
          possible: flags.possible or c.possible,
          unknown: flags.unknown or Map.get(c, :unknown, false),
          callee: true
        })

      item ->
        [{item, flags}]
    end)
  end

  # Lines of a list of flattened items under `prefix`; `more?`: whether
  # the flow goes on after the list.
  defp tree(flat, prefix, more?, st) do
    last = length(flat) - 1

    flat
    |> Enum.with_index()
    |> Enum.flat_map_reduce(st, fn {{item, flags}, i}, st ->
      item_lines(item, flags, prefix, more? or i < last, st)
    end)
  end

  defp item_lines(%{kind: :effect} = e, flags, prefix, _more?, st) do
    line = prefix <> effect_line(e, flags, st)
    {rest, st} = receivers_lines(e.receivers, prefix, st)
    {[line | rest], st}
  end

  defp item_lines(%{kind: :handler} = h, _flags, prefix, _more?, st) do
    flat = flatten(h.items, %{possible: h.possible, unknown: false, callee: false})
    {inner, st} = tree(flat, prefix <> "   ", false, st)
    {["#{prefix}#{h.link.type} #{st.label.(h.element)}#{possible_note(h.possible)}" | inner], st}
  end

  defp item_lines(%{kind: :decision} = d, flags, prefix, more?, st) do
    {id, st} = cid(d, st)
    line = "#{prefix}#{paint(st, :decision, "◇ " <> id)} #{short_condition(d)}"
    {rest, st} = branches_lines(d.branches, flags, prefix, more?, st)
    {[line | rest], st}
  end

  defp item_lines(%{kind: :loop} = l, flags, prefix, _more?, st) do
    {id, st} = cid(l, st)
    {body, st} = tree(flatten(l.body, flags), prefix <> "│  ", true, st)
    {["#{prefix}#{paint(st, :decision, "↻ " <> id)} #{loop_text(l)}" | body], st}
  end

  defp item_lines(%{kind: :catch} = c, flags, prefix, more?, st) do
    {inner, st} = tree(flatten(c.items, flags), prefix <> "   ", more?, st)
    {["#{prefix}on exception #{Query.text(c.exception)}" | inner], st}
  end

  defp item_lines(%{kind: :cut} = c, _flags, prefix, _more?, st),
    do: {["#{prefix}… #{cut_text(c.reason)}"], st}

  defp cut_text(:depth), do: "goes on deeper than --depth"
  defp cut_text(:size), do: "cut: the tree is too large"
  defp cut_text(:expansions), do: "cut: too many methods to follow"

  defp receivers_lines([], _prefix, st), do: {[], st}

  defp receivers_lines(handlers, prefix, st) do
    last = length(handlers) - 1

    handlers
    |> Enum.with_index()
    |> Enum.flat_map_reduce(st, fn {h, i}, st ->
      {head, below} = if i == last, do: {"└─ ", "   "}, else: {"├─ ", "│  "}
      flat = flatten(h.items, %{possible: h.possible, unknown: false, callee: false})
      {inner, st} = tree(flat, prefix <> below, false, st)
      line = "#{prefix}#{head}#{h.link.type} #{st.label.(h.element)}#{possible_note(h.possible)}"
      {[line | inner], st}
    end)
  end

  defp branches_lines(branches, flags, prefix, more?, st) do
    width = branches |> Enum.map(&String.length(Flow.guard_text(&1.guard))) |> Enum.max()
    last = length(branches) - 1

    branches
    |> Enum.with_index()
    |> Enum.flat_map_reduce(st, fn {b, i}, st ->
      {head, below} = if i == last, do: {"└─ ", "   "}, else: {"├─ ", "│  "}
      guard = pad(Flow.guard_text(b.guard), width)
      flat = flatten(b.items, flags)

      case flat do
        [] ->
          {["#{prefix}#{head}#{guard} → #{end_text(b.ends, flags, more?)}"], st}

        [{%{kind: :effect, receivers: []} = e, f}] ->
          {["#{prefix}#{head}#{guard} → " <> effect_line(e, f, st)], st}

        _ ->
          {inner, st} = tree(flat, prefix <> below, more?, st)
          {["#{prefix}#{head}#{String.trim_trailing(guard)}" | inner], st}
      end
    end)
  end

  defp end_text(:throw, _flags, _more?), do: "ends (exception)"
  defp end_text(:return, %{callee: true}, _more?), do: "returns"
  defp end_text(:return, _flags, _more?), do: "ends"
  defp end_text(nil, _flags, true), do: "continues"
  defp end_text(nil, _flags, false), do: "ends"

  defp effect_line(e, flags, st) do
    notes =
      [
        "via #{st.label.(e.via)}",
        if(flags.possible, do: "(possible)"),
        if(flags.unknown or Map.get(e, :unknown, false), do: "(condition unknown)")
      ]
      |> Enum.reject(&is_nil/1)
      |> Enum.map(&paint(st, :dim, &1))

    Enum.join([effect_text(e, st) | notes], "\t")
  end

  defp effect_text(e, st),
    do: "#{paint(st, link_style(e.link.type), e.link.type)} #{contract(e.element)}"

  defp possible_note(true), do: "\t(possible)"
  defp possible_note(false), do: ""

  ## Paths

  defp target_mark(st), do: paint(st, :target, "← target")

  defp path_lines(items, prefix, st) do
    Enum.flat_map_reduce(items, st, &path_item(&1, prefix, &2))
  end

  defp path_item(%{kind: :effect} = e, prefix, st),
    do: {[prefix <> effect_line(e, %{possible: false, unknown: false}, st)], st}

  defp path_item(%{kind: :target, item: nil, element: e}, prefix, st),
    do: {["#{prefix}#{name(e, st)}\t#{target_mark(st)}"], st}

  defp path_item(%{kind: :target, item: %{kind: :effect} = e}, prefix, st) do
    line = effect_line(e, %{possible: false, unknown: false}, st)
    {["#{prefix}#{line}\t#{target_mark(st)}"], st}
  end

  defp path_item(%{kind: :target, element: e}, prefix, st),
    do: {["#{prefix}#{name(e, st)}\t#{target_mark(st)}"], st}

  defp path_item(%{kind: :crossing} = c, prefix, st) do
    line = prefix <> effect_line(c.effect, %{possible: false, unknown: false}, st)

    {rest, st} =
      Enum.flat_map_reduce(c.paths, st, fn p, st ->
        {inner, st} = path_lines(p.items, prefix, st)

        {[
           "#{prefix}#{p.handler.link.type} #{st.label.(p.handler.element)}" <>
             possible_note(p.handler.possible)
           | inner
         ], st}
      end)

    {[line | rest], st}
  end

  defp path_item(%{kind: :must, paths: [_, _ | _]} = m, prefix, st) do
    {id, st} = cid(m, st)
    line = "#{prefix}#{paint(st, :decision, "◇ " <> id)} #{short_condition(m)}\teither way"

    {rest, st} =
      Enum.flat_map_reduce(m.paths, st, fn p, st ->
        {inner, st} = path_lines(p.items, prefix <> "   ", st)
        {["#{prefix}├─ #{Flow.guard_text(p.guard)}" | inner], st}
      end)

    {[line | rest], st}
  end

  defp path_item(%{kind: :must} = m, prefix, st) do
    {id, st} = cid(m, st)
    guards = Enum.map_join(m.guards, " or ", &Flow.guard_text/1)
    every = if m.every, do: " (every pass)", else: ""
    must = paint(st, :heading, "must be #{guards}#{every}")
    line = "#{prefix}#{paint(st, :decision, "◇ " <> id)} #{short_condition(m)}\t#{must}"
    {rest, st} = path_lines(Enum.flat_map(m.paths, & &1.items), prefix, st)
    {[line | rest], st}
  end

  defp path_item(%{kind: :loop} = l, prefix, st) do
    {id, st} = cid(l, st)
    note = if Map.get(l, :inside, false), do: "\tthe target is inside", else: ""
    {body, st} = path_lines(l.body, prefix <> "│  ", st)
    {["#{prefix}#{paint(st, :decision, "↻ " <> id)} #{loop_text(l)}#{note}" | body], st}
  end

  defp path_item(%{kind: :catch} = c, prefix, st) do
    {inner, st} = path_lines(c.items, prefix <> "   ", st)
    {["#{prefix}on exception #{Query.text(c.exception)}" | inner], st}
  end

  defp path_item(%{kind: :decision} = d, prefix, st),
    do: item_lines(d, %{possible: false, unknown: false, callee: true}, prefix, true, st)

  defp path_item(item, prefix, st),
    do: item_lines(item, %{possible: false, unknown: false, callee: true}, prefix, true, st)

  defp exit_lines(paths, st) do
    exits =
      for p <- paths, m <- musts(p.items), b <- m.exits do
        "  #{Map.fetch!(st.ids, decision_key(m))} #{Flow.guard_text(b.guard)} → #{exit_summary(b, st)}"
      end
      |> Enum.uniq()

    if exits == [],
      do: [],
      else: ["", paint(st, :heading, "side exits") <> " (do not reach the target)" | exits]
  end

  defp musts(items) do
    Enum.flat_map(items, fn
      %{kind: :must} = m -> [m | Enum.flat_map(m.paths, &musts(&1.items))]
      %{kind: :crossing} = c -> Enum.flat_map(c.paths, &musts(&1.items))
      %{kind: :loop} = l -> musts(l.body)
      %{kind: :catch} = c -> musts(c.items)
      _ -> []
    end)
  end

  # What a branch that leaves the way does: its first effects, or how it
  # ends.
  defp exit_summary(branch, st) do
    effects =
      branch.items
      |> flatten(%{possible: false, unknown: false, callee: false})
      |> Enum.flat_map(fn
        {%{kind: :effect} = e, _} -> [effect_text(e, st)]
        _ -> []
      end)
      |> Enum.uniq()

    case effects do
      [] -> end_text(branch.ends, %{callee: false}, false)
      [a] -> a
      [a, b] -> "#{a}, #{b}"
      [a, b | _] -> "#{a}, #{b}, …"
    end
  end

  ## Conditions

  defp decision_key(d), do: {d.method.id, d.node}

  defp cid(d, st) do
    key = decision_key(d)

    case Map.fetch(st.ids, key) do
      {:ok, id} ->
        {id, st}

      :error ->
        id = "c#{map_size(st.ids) + 1}"
        {id, %{st | ids: Map.put(st.ids, key, id), order: [d | st.order]}}
    end
  end

  defp conditions_lines(%{order: []}), do: []

  defp conditions_lines(st) do
    lines =
      for d <- Enum.reverse(st.order) do
        at = if d.line, do: ":#{d.line}", else: ""
        id = Map.fetch!(st.ids, decision_key(d))
        "  #{pad(id, 3)} #{st.label.(d.method)}#{at}\n      #{full_condition(d)}"
      end

    ["", paint(st, :heading, "conditions") | Enum.flat_map(lines, &String.split(&1, "\n"))]
  end

  defp full_condition(%{kind: :loop} = l), do: loop_text(l, :full)
  defp full_condition(d), do: condition_text(d)

  defp condition_text(%{condition: c}) when is_binary(c), do: Query.text(c)
  defp condition_text(%{line: line}) when is_integer(line), do: "(computed on line #{line})"
  defp condition_text(_d), do: "(computed)"

  defp short_condition(d), do: d |> condition_text() |> cut(@tree_condition)

  defp loop_text(l, full \\ :short)

  defp loop_text(%{condition: c, stay: stay}, full) when is_binary(c) do
    text = if full == :full, do: Query.text(c), else: cut(Query.text(c), @tree_condition)
    if "false" in stay and "true" not in stay, do: "until #{text}", else: "while #{text}"
  end

  defp loop_text(%{line: line}, _full) when is_integer(line), do: "loop (line #{line})"
  defp loop_text(_l, _full), do: "loop"

  defp cut(text, max) do
    if String.length(text) > max, do: String.slice(text, 0, max - 1) <> "…", else: text
  end

  ## Summaries

  defp impact_summary(result) do
    counts =
      count(length(result.upstream), "upstream trigger") <>
        ", " <> count(length(result.downstream), "downstream effect")

    if Map.get(result, :cut, false),
      do: counts <> "; the search stopped at its bound, the lists may miss some",
      else: counts <> "; the way with its decisions: sdm query path FROM TO"
  end

  defp path_summary(result, st) do
    musts = result.paths |> Enum.flat_map(&musts(&1.items)) |> Enum.uniq_by(&decision_key/1)
    loops = Enum.count(st.order, &(&1.kind == :loop))

    effects = result.paths |> Enum.flat_map(&way_effects(&1.items)) |> length()

    [
      count(length(musts), "decision") <> " must hold",
      count(loops, "loop"),
      count(effects, "effect") <> " on the way"
    ]
    |> Enum.join(", ")
  end

  # The effects on the way of a path, the target's own left out.
  defp way_effects(items) do
    Enum.flat_map(items, fn
      %{kind: :effect} = e ->
        [e.element.id]

      %{kind: :crossing} = c ->
        [c.effect.element.id | Enum.flat_map(c.paths, &way_effects(&1.items))]

      %{kind: :must} = m ->
        Enum.flat_map(m.paths, &way_effects(&1.items))

      %{kind: :loop} = l ->
        way_effects(l.body)

      %{kind: :catch} = c ->
        way_effects(c.items)

      %{kind: :decision} = d ->
        effects([d])

      _ ->
        []
    end)
  end

  defp effects(items) do
    Enum.flat_map(items, fn
      %{kind: :effect} = e -> [e.element.id | effects(e.receivers)]
      %{kind: kind} = c when kind in [:call, :handler, :catch] -> effects(c.items)
      %{kind: :decision} = d -> Enum.flat_map(d.branches, &effects(&1.items))
      %{kind: :loop} = l -> effects(l.body)
      _ -> []
    end)
  end

  defp count(1, noun), do: "1 #{noun}"
  defp count(n, noun), do: "#{n} #{noun}s"

  ## Names

  defp name(element, st) do
    cond do
      contract?(element) -> contract(element)
      element.type == "method" -> st.label.(element)
      true -> Query.text(element.name)
    end
  end

  @doc "The text of a contract: its technology and address, such as `http POST /orders`."
  @spec contract(Element.t()) :: String.t()
  def contract(element) do
    case element.attributes["contract"] do
      %{"technology" => t, "address" => a} when is_binary(t) and is_binary(a) ->
        Query.text("#{t} #{a}")

      _ ->
        Query.text(element.name)
    end
  end

  defp contract?(element), do: SdmSpec.Contract.concept(element.type) != nil

  ## JSON

  @doc "The JSON result of `impact`."
  @spec impact_json(map(), pos_integer()) :: map()
  def impact_json(result, limit) do
    up =
      for t <- Enum.take(result.upstream, limit) do
        %{
          "entry" => summary(t.entry),
          "self" => t.self,
          "called" => t.called,
          "via" => Enum.map(t.via, &summary/1)
        }
      end

    down =
      for e <- Enum.take(result.downstream, limit) do
        %{
          "link" => e.link.type,
          "element" => summary(e.element),
          "via" => Enum.map(e.via, &summary/1),
          "through" => e.through && summary(e.through),
          "possible" => e.possible
        }
      end

    entries = Map.get(result, :information, [])

    information =
      for i <- Enum.take(entries, limit) do
        %{
          "link" => i.link.type,
          "element" => summary(i.element),
          "class" => summary(i.class),
          "attributes" => i.link.attributes
        }
      end

    %{
      "element" => summary(result.element),
      "starts" => Enum.map(Map.get(result, :starts, [result.element]), &summary/1),
      "upstream" => up,
      "downstream" => down,
      "cut" => Map.get(result, :cut, false),
      "information" => information,
      "truncated" =>
        length(result.upstream) > limit or length(result.downstream) > limit or
          length(entries) > limit
    }
  end

  @doc "The JSON result of `path`."
  @spec path_json_result(map(), pos_integer()) :: map()
  def path_json_result(result, limit) do
    {paths, st} =
      Enum.map_reduce(Enum.take(result.paths, limit), state(nil, false), &path_json/2)

    %{
      "from" => summary(result.from),
      "to" => summary(result.to),
      "paths" => paths,
      "reverse" => result.reverse,
      "conditions" => conditions_json(st),
      "truncated" => length(result.paths) > limit
    }
  end

  defp path_json(p, st) do
    {items, st} = items_json(p.items, st)
    {handler, st} = if p.handler, do: item_json(p.handler, st), else: {nil, st}
    json = %{"handler" => handler, "items" => items}
    {if(p[:from], do: Map.put(json, "from", summary(p.from)), else: json), st}
  end

  defp items_json(items, st), do: Enum.map_reduce(items, st, &item_json/2)

  defp item_json(%{kind: :effect} = e, st) do
    {receivers, st} = items_json(e.receivers, st)

    {%{
       "kind" => "effect",
       "link" => e.link.type,
       "element" => summary(e.element),
       "via" => summary(e.via),
       "receivers" => receivers,
       "unknown" => Map.get(e, :unknown, false)
     }, st}
  end

  defp item_json(%{kind: kind} = c, st) when kind in [:call, :handler] do
    {items, st} = items_json(c.items, st)

    {%{
       "kind" => Atom.to_string(kind),
       "link" => c.link.type,
       "element" => summary(c.element),
       "possible" => c.possible,
       "unknown" => Map.get(c, :unknown, false),
       "items" => items
     }, st}
  end

  defp item_json(%{kind: :start} = s, st) do
    {items, st} = items_json(s.items, st)
    {%{"kind" => "start", "element" => summary(s.element), "items" => items}, st}
  end

  defp item_json(%{kind: :decision} = d, st) do
    {id, st} = cid(d, st)

    {branches, st} =
      Enum.map_reduce(d.branches, st, fn b, st ->
        {items, st} = items_json(b.items, st)
        {%{"guard" => b.guard, "ends" => ends_json(b.ends), "items" => items}, st}
      end)

    {%{"kind" => "decision", "condition" => id, "branches" => branches}, st}
  end

  defp item_json(%{kind: :loop} = l, st) do
    {id, st} = cid(l, st)
    {body, st} = items_json(l.body, st)

    {%{
       "kind" => "loop",
       "condition" => id,
       "stay" => l.stay,
       "body" => body,
       "inside" => Map.get(l, :inside, false)
     }, st}
  end

  defp item_json(%{kind: :must} = m, st) do
    {id, st} = cid(m, st)

    {exits, st} =
      Enum.map_reduce(m.exits, st, fn b, st ->
        {items, st} = items_json(b.items, st)
        {%{"guard" => b.guard, "ends" => ends_json(b.ends), "items" => items}, st}
      end)

    {paths, st} =
      Enum.map_reduce(m.paths, st, fn p, st ->
        {items, st} = items_json(p.items, st)
        {%{"guard" => p.guard, "items" => items}, st}
      end)

    {%{
       "kind" => "must",
       "condition" => id,
       "guards" => m.guards,
       "every" => m.every,
       "exits" => exits,
       "paths" => paths
     }, st}
  end

  defp item_json(%{kind: :crossing} = c, st) do
    {effect, st} = item_json(c.effect, st)
    {paths, st} = Enum.map_reduce(c.paths, st, &path_json/2)
    {%{"kind" => "crossing", "effect" => effect, "paths" => paths}, st}
  end

  defp item_json(%{kind: :target} = t, st) do
    {item, st} = if t.item, do: item_json(t.item, st), else: {nil, st}
    {%{"kind" => "target", "element" => summary(t.element), "item" => item}, st}
  end

  defp item_json(%{kind: :catch} = c, st) do
    {items, st} = items_json(c.items, st)
    {%{"kind" => "catch", "exception" => c.exception, "items" => items}, st}
  end

  defp item_json(%{kind: :cut} = c, st),
    do: {%{"kind" => "cut", "reason" => Atom.to_string(c.reason)}, st}

  defp ends_json(nil), do: nil
  defp ends_json(ends), do: Atom.to_string(ends)

  defp conditions_json(st) do
    for d <- Enum.reverse(st.order) do
      %{
        "id" => Map.fetch!(st.ids, decision_key(d)),
        "method" => summary(d.method),
        "node" => d.node,
        "line" => d.line,
        "condition" => d.condition,
        "computed" => d.computed,
        "loop" => d.kind == :loop or Map.has_key?(d, :stay)
      }
    end
  end

  defp summary(e), do: %{"id" => e.id, "type" => e.type, "key" => e.key, "name" => e.name}
end

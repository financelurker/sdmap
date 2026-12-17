# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmCli.Query.Impact do
  @moduledoc """
  The answers of `sdm query impact` and `sdm query path` as text and as
  JSON (see `SdmCore.Query.impact/4` and `SdmCore.Query.path/5`).

  The text is a tree: effects and their receivers, decisions (`◇`) with a
  line per branch, loops (`↻`). The methods in between are not shown;
  each effect names the method that makes it (`via`). A decision is
  numbered (`c1`, `c2`, …, in the order of the output) and its condition
  is cut to #{40} characters in the tree; the `conditions` section at the
  end gives each one in full, with its method and line. A last line
  starting with `#` sums up the answer.

  The JSON answer holds the same tree: items with a `kind` (`start`, `effect`,
  `call`, `handler`, `decision`, `loop`, `must`, `crossing`, `target`,
  `catch`, `cut`), decisions by their number, and the list of
  `conditions`.
  """

  alias SdmCli.Query
  alias SdmCore.Query.Flow
  alias SdmSdk.Element

  @tree_condition 40

  @typedoc "Names a method for people, such as `OrderService.place`."
  @type label :: (Element.t() -> String.t())

  ## Text

  @doc "The text of an answer of `impact`, cut to `limit` items at the top of each section."
  @spec impact_text(map(), label(), pos_integer(), pos_integer()) :: [String.t()]
  def impact_text(result, label, limit, depth) do
    st = state(label)
    {up, st} = upstream_lines(result.upstream, limit, depth, st)
    {down, st} = downstream_lines(result.element, result.downstream, limit, st)

    ["upstream triggers"] ++
      up ++
      ["", "downstream effects"] ++
      down ++ conditions_lines(st) ++ ["# " <> impact_summary(result, st)]
  end

  @doc "The text of an answer of `path`; no lines if there is no path."
  @spec path_text(map(), label(), pos_integer()) :: [String.t()]
  def path_text(%{paths: []}, _label, _limit), do: []

  def path_text(result, label, limit) do
    st = state(label)
    header = "path\t#{name(result.from, st)} → #{name(result.to, st)}"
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
      lines ++ more ++ exits ++ conditions_lines(st) ++ ["# " <> path_summary(result, st)]
  end

  defp indent(lines), do: Enum.map(lines, &("  " <> &1))

  defp state(label), do: %{label: label, ids: %{}, order: []}

  defp more_line(total, limit, prefix) when total > limit,
    do: ["#{prefix}… #{total - limit} more; raise --limit for more"]

  defp more_line(_total, _limit, _prefix), do: []

  ## Upstream

  defp upstream_lines([], _limit, depth, st),
    do: {["  (none in the map within --depth #{depth})"], st}

  defp upstream_lines(entries, limit, _depth, st) do
    blocks = for e <- entries, block <- entry_blocks(e), do: block
    {lines, st} = Enum.flat_map_reduce(Enum.take(blocks, limit), st, &entry_lines/2)
    {lines ++ more_line(length(blocks), limit, "  "), st}
  end

  defp entry_blocks(%{self: true} = e), do: [{:self, e}]
  defp entry_blocks(e), do: for(p <- e.paths, do: {:path, e.entry, p})

  defp entry_lines({:self, e}, st) do
    note =
      if e.called,
        do: "(the element itself; code of this map also uses it)",
        else: "(the element itself; no code of this map uses it)"

    {["  #{contract(e.entry)}\t#{note}"], st}
  end

  defp entry_lines({:path, entry, p}, st) do
    head = "  #{contract(entry)}\tvia #{st.label.(p.handler.element)}"
    {lines, st} = compact(p.items, "  ", st)
    {[head | lines], st}
  end

  # A path with only its decisions, its crossings and its target.
  defp compact(items, prefix, st) do
    shown = Enum.filter(items, &(&1.kind in [:must, :crossing, :target, :loop, :catch]))
    shown = Enum.filter(shown, &(&1.kind != :loop or Map.get(&1, :inside, false)))
    shown = Enum.reject(shown, &(&1.kind == :must and &1.paths == []))

    case shown do
      [] -> {[], st}
      [one] -> compact_item(one, prefix, st)
      many -> Enum.flat_map_reduce(many, st, &compact_item(&1, prefix, &2))
    end
  end

  defp compact_item(%{kind: :target, element: e}, prefix, st),
    do: {["#{prefix}└─ → #{name(e, st)}"], st}

  defp compact_item(%{kind: :crossing} = c, prefix, st) do
    line = "#{prefix}└─ #{effect_text(c.effect)}"

    {rest, st} =
      Enum.flat_map_reduce(c.paths, st, fn p, st ->
        {inner, st} = compact(p.items, prefix <> "   ", st)
        {["#{prefix}   #{p.handler.link.type} #{st.label.(p.handler.element)}" | inner], st}
      end)

    {[line | rest], st}
  end

  defp compact_item(%{kind: :must} = m, prefix, st) do
    {id, st} = cid(m, st)
    line = "#{prefix}└─ ◇ #{id} #{short_condition(m)}"
    inner = prefix <> "   "
    exits = Enum.map(m.exits, &{&1.guard, :exit, &1})
    paths = Enum.map(m.paths, &{&1.guard, :path, &1})
    rows = Enum.sort_by(exits ++ paths, &guard_order(m, elem(&1, 0)))
    width = rows |> Enum.map(&String.length(Flow.guard_text(elem(&1, 0)))) |> Enum.max()

    {rest, st} =
      rows
      |> Enum.with_index()
      |> Enum.flat_map_reduce(st, fn {row, i}, st ->
        compact_row(row, inner, width, i == length(rows) - 1, st)
      end)

    {[line | rest], st}
  end

  defp compact_item(%{kind: :loop} = l, prefix, st) do
    {id, st} = cid(l, st)
    {inner, st} = compact(l.body, prefix <> "   ", st)
    {["#{prefix}└─ ↻ #{id} #{loop_text(l)}" | inner], st}
  end

  defp compact_item(%{kind: :catch} = c, prefix, st) do
    {inner, st} = compact(c.items, prefix <> "   ", st)
    {["#{prefix}└─ on exception #{Query.text(c.exception)}" | inner], st}
  end

  # A branch of a decision on a path: where it leaves, or the path on.
  defp compact_row({guard, kind, b}, inner, width, last?, st) do
    branch = inner <> if(last?, do: "└─ ", else: "├─ ") <> pad(Flow.guard_text(guard), width)
    below = inner <> if(last?, do: "   ", else: "│  ")

    case {kind, kind == :path && compact(b.items, below, st)} do
      {:exit, _} ->
        {[branch <> " → " <> exit_summary(b, st)], st}

      {:path, {[only], st}} ->
        {[branch <> " " <> String.replace_prefix(only, below <> "└─ ", "")], st}

      {:path, {lines, st}} ->
        {[String.trim_trailing(branch) | lines], st}
    end
  end

  defp guard_order(m, guard) do
    guards = Enum.map(m.exits, & &1.guard) ++ Enum.map(m.paths, & &1.guard)
    {rank(guard), Enum.find_index(guards, &(&1 == guard))}
  end

  defp rank("true"), do: 0
  defp rank("false"), do: 1
  defp rank("default"), do: 3
  defp rank(_), do: 2

  defp pad(text, width), do: String.pad_trailing(text, width)

  ## Downstream

  defp downstream_lines(_element, [], _limit, st), do: {["  (none)"], st}

  defp downstream_lines(element, items, limit, st) do
    items =
      case {contract?(element), items} do
        {true, [%{kind: :handler} = only]} -> only.items
        _ -> items
      end

    flat = flatten(items, %{possible: false, unknown: false, callee: false})
    {lines, st} = tree(Enum.take(flat, limit), "  ", false, st)

    case {lines, flat} do
      {[], _} -> {["  (no effects)"], st}
      _ -> {lines ++ more_line(length(flat), limit, "  "), st}
    end
  end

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

  defp item_lines(%{kind: :start} = s, _flags, prefix, _more?, st) do
    items =
      case {contract?(s.element), s.items} do
        {true, [%{kind: :handler} = only]} -> only.items
        _ -> s.items
      end

    flat = flatten(items, %{possible: false, unknown: false, callee: false})
    {inner, st} = tree(flat, prefix <> "   ", false, st)
    {["#{prefix}#{name(s.element, st)}" | inner], st}
  end

  defp item_lines(%{kind: :handler} = h, _flags, prefix, _more?, st) do
    flat = flatten(h.items, %{possible: h.possible, unknown: false, callee: false})
    {inner, st} = tree(flat, prefix <> "   ", false, st)
    {["#{prefix}#{h.link.type} #{st.label.(h.element)}#{possible_note(h.possible)}" | inner], st}
  end

  defp item_lines(%{kind: :decision} = d, flags, prefix, more?, st) do
    {id, st} = cid(d, st)
    line = "#{prefix}◇ #{id} #{short_condition(d)}"
    {rest, st} = branches_lines(d.branches, flags, prefix, more?, st)
    {[line | rest], st}
  end

  defp item_lines(%{kind: :loop} = l, flags, prefix, _more?, st) do
    {id, st} = cid(l, st)
    {body, st} = tree(flatten(l.body, flags), prefix <> "│  ", true, st)
    {["#{prefix}↻ #{id} #{loop_text(l)}" | body], st}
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

    Enum.join([effect_text(e) | notes], "\t")
  end

  defp effect_text(e), do: "#{e.link.type} #{contract(e.element)}"

  defp possible_note(true), do: "\t(possible)"
  defp possible_note(false), do: ""

  ## Paths

  defp path_lines(items, prefix, st) do
    Enum.flat_map_reduce(items, st, &path_item(&1, prefix, &2))
  end

  defp path_item(%{kind: :effect} = e, prefix, st),
    do: {[prefix <> effect_line(e, %{possible: false, unknown: false}, st)], st}

  defp path_item(%{kind: :target, item: nil, element: e}, prefix, st),
    do: {["#{prefix}#{name(e, st)}\t← target"], st}

  defp path_item(%{kind: :target, item: %{kind: :effect} = e}, prefix, st),
    do: {[prefix <> effect_line(e, %{possible: false, unknown: false}, st) <> "\t← target"], st}

  defp path_item(%{kind: :target, element: e}, prefix, st),
    do: {["#{prefix}#{name(e, st)}\t← target"], st}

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
    line = "#{prefix}◇ #{id} #{short_condition(m)}\teither way"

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
    line = "#{prefix}◇ #{id} #{short_condition(m)}\tmust be #{guards}#{every}"
    {rest, st} = path_lines(Enum.flat_map(m.paths, & &1.items), prefix, st)
    {[line | rest], st}
  end

  defp path_item(%{kind: :loop} = l, prefix, st) do
    {id, st} = cid(l, st)
    note = if Map.get(l, :inside, false), do: "\tthe target is inside", else: ""
    {body, st} = path_lines(l.body, prefix <> "│  ", st)
    {["#{prefix}↻ #{id} #{loop_text(l)}#{note}" | body], st}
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

    if exits == [], do: [], else: ["", "side exits (do not reach the target)" | exits]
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
  defp exit_summary(branch, _st) do
    effects =
      branch.items
      |> flatten(%{possible: false, unknown: false, callee: false})
      |> Enum.flat_map(fn
        {%{kind: :effect} = e, _} -> [effect_text(e)]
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

    ["", "conditions" | Enum.flat_map(lines, &String.split(&1, "\n"))]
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

  defp impact_summary(result, st) do
    triggers = length(result.upstream)
    effects = result.downstream |> effects() |> Enum.uniq() |> length()
    {decisions, loops} = Enum.split_with(st.order, &(&1.kind != :loop))

    [
      count(triggers, "upstream trigger"),
      count(effects, "downstream contract"),
      count(length(decisions), "decision"),
      count(length(loops), "loop")
    ]
    |> Enum.join(", ")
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
      %{kind: kind} = c when kind in [:call, :handler, :catch, :start] -> effects(c.items)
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
    st = state(nil)

    {up, st} =
      result.upstream
      |> Enum.take(limit)
      |> Enum.map_reduce(st, fn e, st ->
        {paths, st} = Enum.map_reduce(e.paths, st, &path_json/2)

        {%{
           "entry" => summary(e.entry),
           "self" => e.self,
           "called" => Map.get(e, :called, false),
           "paths" => paths
         }, st}
      end)

    {down, st} = items_json(Enum.take(result.downstream, limit), st)

    %{
      "element" => summary(result.element),
      "starts" => Enum.map(Map.get(result, :starts, [result.element]), &summary/1),
      "upstream" => up,
      "downstream" => down,
      "conditions" => conditions_json(st),
      "truncated" => length(result.upstream) > limit or length(result.downstream) > limit
    }
  end

  @doc "The JSON result of `path`."
  @spec path_json_result(map(), pos_integer()) :: map()
  def path_json_result(result, limit) do
    {paths, st} = Enum.map_reduce(Enum.take(result.paths, limit), state(nil), &path_json/2)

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

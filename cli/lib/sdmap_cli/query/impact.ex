# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapCli.Query.Impact do
  @moduledoc """
  The answers of `sdmap query impact` and `sdmap query path` as text and as
  JSON (see `SdmapCore.Query.impact/4` and `SdmapCore.Query.path/5`).

  `impact` gives Markdown in sections, each only if it has
  items: the `element`; what it is `triggered by`, the entries of the
  map; its `effects`, an effect that lies behind a request, a message or
  written data indented under the effect that leads there, and one that
  stands elsewhere as a line with `(repeated)` wherever else the code
  right behind such an effect makes it too, or as one line `as behind … above` where
  it makes all that stands behind another one; and, for a
  class, a data type or a table, where it is `shown to users`: the
  interactions that carry it and the parts of the user interface that
  present it, with the fields they name. Then come the sections of
  `SdmapLifecycle.Report`: what the entries do to the records of a dataset,
  or what an entry runs after. Technologies and kinds stand as
  stereotypes (`«sql»`). With `--details`, each item adds the methods it
  comes through (`via`), its id (the first 8 digits) and its key, in
  double quotes, so that they can be copied into other queries.

  `path` gives a tree: effects on the way, decisions (`◇`) with the
  branch they need and their side exits, loops (`↻`) and the target. A
  decision is numbered (`c1`, `c2`, …, in the order of the output) and its
  condition is cut to #{40} characters in the tree; the `conditions`
  section at the end gives each one in full, with its method and line.

  With colors on, the text marks section headings, link types, decisions
  and the target with ANSI colors; without, the bytes are the same as before.
  The JSON answers never hold colors. The JSON answer of `path` holds the
  tree: items with a `kind` (`effect`, `call`, `handler`, `decision`,
  `loop`, `must`, `crossing`, `target`, `catch`, `unless`, `cut`), decisions by
  their number, and the list of `conditions`.
  """

  alias SdmapCli.Query
  alias SdmapCore.Query.Aspects
  alias SdmapLifecycle.Report
  alias SdmapReach.{Flow, Words}
  alias SdmapSdk.Element
  alias SdmapUml.Gaps

  @tree_condition 60

  @typedoc "Names a method for people, such as `OrderService.place`."
  @type label :: (Element.t() -> String.t())

  ## Text

  @doc """
  The text of an answer of `impact`, as Markdown: the sections
  `element`, `triggered by`, `effects`, for data `shown to users`, and
  those of `SdmapLifecycle.Report` (many equal lines are one, which names all
  its entries with `details`), each only if it has items, cut to
  `limit` items each. An effect that
  lies behind a request, a message or written data stands, indented,
  under the effect that leads there; where the code right behind another
  one makes it too, a line names it there (`repeated`), or one line the other one
  behind which all of that stands (`same`). With `details`
  in the result, each item adds the methods that make it (`via`), its id
  and its key, in double quotes; with `verbose`, the notes of the analysis are
  listed, without it counted; `color`: whether to use ANSI colors.
  """
  @spec impact_text(map(), label(), pos_integer(), boolean()) :: [String.t()]
  def impact_text(result, label, limit, color \\ false) do
    st =
      label
      |> state(color)
      |> Map.merge(%{
        details: Map.get(result, :details, false),
        verbose: Map.get(result, :verbose, false),
        lookup: Map.get(result, :lookup, fn _id -> nil end),
        across: Map.get(result, :across),
        back: Map.get(result, :back),
        unread: Map.get(result, :unread, false),
        limit: limit
      })

    [
      {"element", element_lines(result.element, st)},
      {"triggered by", trigger_lines(result, limit, st)},
      {"effects", effect_lines(result, limit, st)},
      {"notes of the analysis", gap_lines(result, limit, st)},
      {"shown to users", shown_lines(result, limit, st)}
      | for(s <- Map.get(result, :lifecycle, []), do: {s.title, lifecycle_lines(s, limit, st)})
    ]
    |> Enum.reject(fn {_heading, lines} -> lines == [] end)
    |> Enum.map(fn {heading, lines} -> [paint(st, :section, "## " <> heading), "" | lines] end)
    |> Enum.intersperse([""])
    |> List.flatten()
  end

  # What the analysis reports about the code and the contracts that the answer
  # goes through: mostly what the map does not know, so it may miss something.
  defp gap_lines(result, limit, st) do
    gaps =
      result
      |> Map.get(:gaps, [])
      |> gap_texts(st.label, if(st.verbose, do: nil, else: "--verbose"))

    lines = for text <- Enum.take(gaps, limit), do: "- " <> text
    lines ++ more_line(length(gaps), limit, "- ")
  end

  @doc """
  What the analysis reports about elements: how much in one line, which says that
  `option` lists it; without one, each place with the name of its element.
  """
  @spec gap_texts([Element.t()], label(), String.t() | nil) :: [String.t()]
  def gap_texts(elements, label, option) do
    named =
      for e <- elements do
        {e, if(e.type == "function", do: label.(e), else: "«#{stereotype(e)}» #{display(e)}")}
      end

    case Gaps.all(named) do
      texts when option == nil or texts == [] -> Enum.map(texts, &Query.text/1)
      [_] -> ["1 note of the analysis, show it with #{option}"]
      texts -> ["#{length(texts)} notes of the analysis, list them with #{option}"]
    end
  end

  @doc "An element with what the analysis reports about it, in JSON."
  @spec gap_json(Element.t()) :: map()
  def gap_json(e),
    do: %{
      "notes" => %{
        "element" => Query.summary(e),
        "diagnostics" => e.attributes["diagnostics"]
      }
    }

  defp gaps_json(result, limit) do
    for e <- result |> Map.get(:gaps, []) |> Enum.take(limit), do: gap_json(e)["notes"]
  end

  defp lifecycle_lines(section, limit, st) do
    entry = &"«#{stereotype(&1)}» #{display(&1)}"
    items = Enum.take(section.items, limit)
    items = if st.details, do: items, else: Report.brief(items, "--details")
    lines = Report.lines(items, &Query.text/1, entry)
    note = if section.note, do: [paint(st, :dim, "# " <> section.note)], else: []
    lines ++ more_line(length(section.items), limit, "- ") ++ note
  end

  defp element_lines(element, st) do
    name = if element.type == "function", do: st.label.(element), else: display(element)

    ["- «#{stereotype(element)}» " <> paint(st, :heading, name)] ++
      if(st.across, do: ["- map: #{Query.text(st.across.map)}"], else: []) ++
      if(element.source, do: ["- source: #{Query.text(element.source)}"], else: []) ++
      if st.details do
        ["- key #{quoted(element.key)}", "- id #{quoted(short_id(element))}"] ++
          case ancestors(element, st) do
            [] ->
              []

            parents ->
              ["- in: " <> Enum.map_join(parents, " > ", &"#{&1.type} #{Query.text(&1.name)}")]
          end
      else
        []
      end
  end

  # The entries that set the element off, without the element itself, each with
  # where it comes from in other maps.
  defp trigger_lines(result, limit, st) do
    %{items: items, total: total} = result.upstream
    {self, triggers} = Enum.split_with(items, & &1.self)

    own = for t <- self, line <- List.wrap(unsent(t, st)) ++ origin_lines(t, "", st), do: line
    # What stands at the top is an item of the list.
    own = for line <- own, do: if(String.starts_with?(line, " "), do: line, else: "- " <> line)

    lines =
      for t <- Enum.take(triggers, limit) do
        note = Words.later(t.later) ++ List.wrap(unsent(t, st))

        [
          "- «#{stereotype(t.entry)}» #{display(t.entry)}#{notes(note)}",
          detail_lines(t, "  ", st) | origin_lines(t, "  ", st)
        ]
      end

    own ++ List.flatten(lines) ++ more_line(total - length(self), limit, "- ")
  end

  defp origin_lines(_trigger, _indent, %{back: nil}), do: []

  defp origin_lines(t, indent, st) do
    for step <- Map.get(st.back.onward, t.entry.id, []),
        line <-
          step_lines(step, indent, st, {"←", &trigger_lines(&1, st.limit, %{&2 | back: &3})}),
        do: line
  end

  defp unsent(t, st) do
    cond do
      t.called or not message?(t.entry) -> nil
      st.back == nil -> Words.about_all("no publisher in the map", st.unread)
      Map.has_key?(st.back.onward, t.entry.id) -> nil
      true -> Words.about_all("no publisher among the maps", st.unread)
    end
  end

  defp effect_lines(result, limit, st) do
    shown = Enum.take(result.downstream, limit)
    st = Map.merge(st, by_contract(shown, result))
    ids = MapSet.new(shown, & &1.element.id)
    roots = Enum.filter(shown, &(&1.through == nil or not MapSet.member?(ids, &1.through.id)))
    {lines, done} = nest(roots, 0, MapSet.new(), st)
    # Effects that only lie behind each other (a cycle) start at the top.
    rest = Enum.reject(shown, &MapSet.member?(done, effect_key(&1)))
    {rest_lines, _done} = nest(rest, 0, done, st)

    cut =
      if Map.get(result, :cut, false),
        do: ["- … the search stopped at its bound; the lists may miss some"],
        else: []

    lines ++ rest_lines ++ more_line(length(result.downstream), limit, "- ") ++ cut
  end

  # The lines of effects, each followed by those that lie behind it; an
  # effect lies behind the first effect on its `through`.
  defp nest(effects, depth, done, st) do
    Enum.flat_map_reduce(effects, done, fn
      %{as: as}, done ->
        {[spaces(depth) <> "- as behind «#{stereotype(as)}» #{display(as)} above"], done}

      e, done ->
        if MapSet.member?(done, effect_key(e)) do
          {[], done}
        else
          done = MapSet.put(done, effect_key(e))
          {lines, done} = nest(behind(e, st), depth + 1, done, st)
          {effect_item(e, depth, st) ++ lines, done}
        end
    end)
  end

  defp spaces(depth), do: String.duplicate("  ", depth)

  # The first effect on each contract, and what stands behind a contract: the effects, those
  # repeated there, or that it is the same as behind another one, in the order of the code.
  defp by_contract(shown, result) do
    placed = for {%{through: %{id: id}} = e, i} <- Enum.with_index(shown), do: {id, {i, 1}, e}

    again =
      for key <- [:repeated, :same], r <- Map.get(result, key, []) do
        {r.through.id, {r.before, 0}, r}
      end

    behind =
      (placed ++ again) |> Enum.sort_by(&elem(&1, 1)) |> Enum.group_by(&elem(&1, 0), &elem(&1, 2))

    first = for e <- Enum.reverse(shown), into: %{}, do: {e.element.id, effect_key(e)}
    %{behind: behind, first: first}
  end

  defp behind(e, st),
    do:
      if(st.first[e.element.id] == effect_key(e),
        do: Map.get(st.behind, e.element.id, []),
        else: []
      )

  # One that is only repeated behind a contract (it has `before`) is a
  # line of its own there.
  defp effect_key(%{before: _} = e), do: {e.link.type, e.element.id, e.through.id}
  defp effect_key(e), do: {e.link.type, e.element.id}

  defp effect_item(e, depth, st) do
    indent = spaces(depth)

    note =
      [
        if(e.possible, do: "possible"),
        if(e.conditional, do: "conditional"),
        Words.later(e.later),
        SdmapReach.stored(e.link),
        if(not Map.get(e, :received, true), do: unreceived(e, st)),
        if(e[:any_order], do: Words.any_order()),
        # Data shared between applications is not followed across maps.
        if(st.across && e.link.type == "writes", do: "other maps not checked"),
        if(Map.has_key?(e, :before), do: "repeated")
      ]
      |> List.flatten()
      |> Enum.reject(&is_nil/1)

    verb = paint(st, link_style(e.link.type), verb(e.link.type))
    line = "#{indent}- #{verb} «#{stereotype(e.element)}» #{display(e.element)}#{notes(note)}"
    onward = if Map.has_key?(e, :before), do: [], else: onward_lines(e, indent <> "  ", st)
    [line | detail_lines(e, indent <> "  ", st)] ++ onward
  end

  defp unreceived(e, %{across: nil} = st), do: Words.unserved(e.link.type, st.unread)

  defp unreceived(e, st) do
    if Map.has_key?(st.across.onward, e.element.id),
      do: nil,
      else: Words.unserved(e.link.type, st.unread, "among the maps")
  end

  # Where the flow goes on in other maps from the contract of `e`: each
  # map, with the effects there indented under it. Several maps that offer
  # one call are alternatives (`one of`); a message reaches them all.
  defp onward_lines(_e, _indent, %{across: nil}), do: []

  defp onward_lines(e, indent, st) do
    steps = Map.get(st.across.onward, e.element.id, [])

    one_of =
      if length(steps) > 1 and e.link.type == "requests",
        do: ["#{indent}→ one of: " <> Enum.map_join(steps, " | ", &"map #{Query.text(&1.map)}")],
        else: []

    below = {"→", &effects_there/3}
    one_of ++ Enum.flat_map(steps, &step_lines(&1, indent, st, below))
  end

  defp effects_there(answer, st, followed) do
    st = %{st | across: followed}
    note = if st.verbose, do: "- note: ", else: "- "
    gaps = for "- " <> gap <- gap_lines(answer, st.limit, st), do: note <> gap
    effect_lines(answer, st.limit, st) ++ gaps
  end

  @doc """
  The notes of a step into another map (see `SdmapCore.Query.Maps`): whether
  the contracts only possibly meet, and why the flow does not go on there.
  """
  @spec step_notes(map()) :: [String.t()]
  def step_notes(step) do
    [
      if(not step.certain, do: "possible"),
      case step.then do
        :above -> "already above, not repeated"
        :cut -> "cut: more maps"
        {:error, _} -> "map not built"
        _ -> nil
      end
    ]
    |> Enum.reject(&is_nil/1)
  end

  # A step into another map, with the lines that `below` gives of the answer there.
  defp step_lines(step, indent, st, {arrow, below}) do
    {target, then} =
      case step.then do
        %{answer: answer} = followed ->
          {"«#{stereotype(answer.element)}» #{display(answer.element)}", followed}

        _ ->
          {"«#{Query.text(step.technology)}» #{Query.text(step.name)}", step.then}
      end

    line =
      "#{indent}#{paint(st, :dim, arrow)} map #{Query.text(step.map)}: #{target}#{notes(step_notes(step))}"

    case then do
      %{answer: answer} = followed ->
        st = Map.put(st, :lookup, Map.get(answer, :lookup, fn _id -> nil end))
        [line | for(l <- below.(answer, st, followed), do: indent <> "  " <> l)]

      _ ->
        [line]
    end
  end

  @verbs %{
    "reads" => "read",
    "writes" => "write",
    "publishes" => "publish",
    "requests" => "request"
  }

  defp verb(type), do: Map.get(@verbs, type, type)

  # Where the data meets a human: the interactions that carry it and the
  # parts of the user interface that present it, with the fields.
  defp shown_lines(result, limit, st) do
    entries = Map.get(result, :information, [])

    lines =
      for %{link: link, element: x, class: class} <- Enum.take(entries, limit) do
        verb = if link.type == "carries", do: "carried by", else: "shown by"
        of = if class.id == result.element.id, do: "", else: " for #{Query.text(class.name)}"
        fields = fields(link)
        fields = if fields == "", do: "", else: ", " <> fields
        note = if SdmapSdk.Link.possible?(link), do: ["possible"], else: []
        line = "- #{verb} #{shown_name(x, st)}#{of}#{fields}#{notes(note)}"
        [line | if(st.details, do: ["  - " <> id_key(x)], else: [])]
      end

    List.flatten(lines) ++ more_line(length(entries), limit, "- ")
  end

  # A part of the user interface by its kind and label, with its screen.
  defp shown_name(element, st) do
    case get_in(element.attributes, ["ui", "kind"]) do
      kind when is_binary(kind) ->
        label = String.replace_prefix(element.name, kind <> " ", "")

        screen =
          case Enum.find(Enum.reverse(ancestors(element, st)), &(&1.type == "screen")) do
            nil -> ""
            s -> " (screen #{Query.text(s.name)})"
          end

        "«#{Query.text(kind)}» #{Query.text(label)}#{screen}"

      _ ->
        "«#{stereotype(element)}» #{display(element)}"
    end
  end

  # The fields a `carries` or `presents` link names, by role.
  defp fields(link) do
    for role <- ~w(input output shows edits errors),
        value = link.attributes[role],
        is_list(value) do
      case value do
        [] -> "#{role} all"
        paths -> "#{role} " <> Enum.map_join(paths, ", ", &Query.text/1)
      end
    end
    |> Enum.join("; ")
  end

  # With details: the methods an item comes through, its id and its key.
  defp detail_lines(_item, _indent, %{details: false}), do: []

  defp detail_lines(item, indent, st) do
    element = Map.get(item, :entry) || item.element

    via =
      case item.via |> Enum.map(st.label) |> Enum.uniq() do
        [] -> []
        names -> ["#{indent}- via " <> Enum.map_join(names, ", ", &quoted/1)]
      end

    via ++ ["#{indent}- " <> id_key(element)]
  end

  defp id_key(element), do: "id #{quoted(short_id(element))}, key #{quoted(element.key)}"

  defp notes([]), do: ""
  defp notes(notes), do: " (" <> Enum.join(notes, ", ") <> ")"

  # A value to copy: escaped, in double quotes.
  defp quoted(value),
    do: "\"" <> (value |> Query.text() |> String.replace("\"", "\\\"")) <> "\""

  defp short_id(element), do: String.slice(element.id, 0, 8)

  defp ancestors(%{parent: nil}, _st), do: []

  defp ancestors(%{parent: parent}, st) do
    case st.lookup.(parent) do
      nil -> []
      p -> ancestors(p, st) ++ [p]
    end
  end

  # The technology of a contract, the kind of a part of the user
  # interface, the stereotypes of a component, the kind of a unit or
  # function in its language (such as `method`), or else the type.
  defp stereotype(element) do
    case element.attributes do
      %{"contract" => %{"technology" => t}} when is_binary(t) -> Query.text(t)
      %{"ui" => %{"kind" => kind}} when is_binary(kind) -> Query.text(kind)
      %{"stereotypes" => [_ | _] = names} -> Enum.map_join(names, ", ", &Query.text/1)
      _ -> code_kind(element) || element.type
    end
  end

  defp code_kind(%{type: type, attributes: %{"kind" => kind}})
       when type in ["unit", "function"] and is_binary(kind),
       do: Query.text(kind)

  defp code_kind(_element), do: nil

  @doc """
  The name of an element as `impact`, `path` and the sequence diagram show
  it: `SdmapSpec.Contract.shown_name/1`.
  """
  @spec display(Element.t()) :: String.t()
  def display(element), do: Query.text(SdmapSpec.Contract.shown_name(element))

  defp message?(element), do: SdmapSpec.Contract.concept(element.type) == "message"

  @doc "The text of an answer of `path`; no lines if there is no path."
  @spec path_text(map(), label(), pos_integer(), boolean()) :: [String.t()]
  def path_text(result, label, limit, color \\ false)
  def path_text(%{paths: []}, _label, _limit, _color), do: []

  def path_text(result, label, limit, color) do
    st = %{
      state(label, color)
      | mark: Map.get(result, :mark, "← target"),
        verbose: Map.get(result, :verbose, false)
    }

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
    gaps = gap_lines(result, limit, st)
    gaps = if gaps != [], do: ["", paint(st, :heading, "notes of the analysis") | gaps], else: []

    [header] ++
      lines ++
      more ++
      exits ++ gaps ++ conditions_lines(st) ++ [paint(st, :dim, "# " <> path_summary(result, st))]
  end

  defp indent(lines), do: Enum.map(lines, &("  " <> &1))

  defp state(label, color),
    do: %{label: label, color: color, ids: %{}, order: [], mark: "← target", verbose: false}

  # ANSI colors, only the 16 standard ones, so that the terminal's own
  # scheme decides the shades: headings bold, writes red, reads blue,
  # requests and messages magenta, decisions and loops yellow, the target
  # green, notes dim. Text from the map is escaped before (`Query.text/1`),
  # so it cannot hold escapes of its own.
  @styles %{
    section: "\e[1;36m",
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

  @flags %{
    possible: false,
    unknown: false,
    around: false,
    among: nil,
    beside: nil,
    later: [],
    callee: false
  }

  # The items with calls replaced by what happens in them, each with the
  # notes of the calls it came through.
  defp flatten(items, flags) do
    Enum.flat_map(items, fn
      %{kind: :call} = c ->
        # What code intercepts runs as surely as the call that code is at.
        {around, beside} =
          if Map.get(c, :inside, false),
            do: {flags.around, flags.beside},
            else: {flags.possible, flags.among}

        flatten(c.items, %{
          possible: around or c.possible,
          around: around,
          among: Aspects.among(c.link) || beside,
          beside: beside,
          unknown: flags.unknown or Map.get(c, :unknown, false),
          later: flags.later,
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
    {rest, st} = receivers_lines(e.receivers, e.later, prefix, st)
    {[line | rest], st}
  end

  defp item_lines(%{kind: :handler} = h, flags, prefix, _more?, st) do
    flat = flatten(h.items, %{@flags | possible: h.possible, later: h.later})
    {inner, st} = tree(flat, prefix <> "   ", false, st)

    {["#{prefix}#{h.link.type} #{st.label.(h.element)}#{handler_notes(h, flags.later)}" | inner],
     st}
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

  defp item_lines(%{kind: :unless} = u, flags, prefix, more?, st) do
    {inner, st} = tree(flatten(u.items, flags), prefix, more?, st)
    {["#{prefix}#{unless_text(u)}" | inner], st}
  end

  defp item_lines(%{kind: :cut} = c, _flags, prefix, _more?, st),
    do: {["#{prefix}… #{cut_text(c.reason)}"], st}

  defp unless_text(u), do: "unless #{Query.text(Enum.join(u.exceptions, " or "))} is thrown"

  defp cut_text(:depth), do: "goes on deeper than --depth"
  defp cut_text(:size), do: "cut: the tree is too large"
  defp cut_text(:expansions), do: "cut: too many methods to follow"

  defp receivers_lines([], _later, _prefix, st), do: {[], st}

  defp receivers_lines(handlers, later, prefix, st) do
    last = length(handlers) - 1

    handlers
    |> Enum.with_index()
    |> Enum.flat_map_reduce(st, fn {h, i}, st ->
      {head, below} = if i == last, do: {"└─ ", "   "}, else: {"├─ ", "│  "}

      flat =
        flatten(h.items, %{@flags | possible: h.possible, later: h.later})

      {inner, st} = tree(flat, prefix <> below, false, st)
      line = "#{prefix}#{head}#{h.link.type} #{st.label.(h.element)}#{handler_notes(h, later)}"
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
        later_note(e.later -- flags.later),
        if(flags.possible or e.possible, do: "(possible)"),
        if(flags.unknown or Map.get(e, :unknown, false), do: "(condition unknown)"),
        among_note(flags.among || Map.get(e, :among))
      ]
      |> Enum.reject(&is_nil/1)
      |> Enum.map(&paint(st, :dim, &1))

    Enum.join([effect_text(e, st) | notes], "\t")
  end

  defp among_note(nil), do: nil
  defp among_note(among), do: "(#{Aspects.among_text(among)})"

  defp later_note([]), do: nil
  defp later_note(later), do: "(#{later |> Words.later() |> Enum.join(", ")})"

  defp effect_text(e, st),
    do: "#{paint(st, link_style(e.link.type), e.link.type)} #{contract(e.element)}"

  # Of a method that receives a contract, unless that is `known` from where it stands.
  defp handler_notes(h, known) do
    notes = [later_note(h.later -- known), if(h.possible, do: "(possible)")]
    for note <- notes, note != nil, into: "", do: "\t" <> note
  end

  ## Paths

  # A path within a map that the flow only passes ends where it leaves the
  # map, not at the target of the question.
  defp target_mark(st), do: paint(st, :target, st.mark)

  defp path_lines(items, prefix, st) do
    Enum.flat_map_reduce(items, st, &path_item(&1, prefix, &2))
  end

  defp path_item(%{kind: :effect} = e, prefix, st),
    do: {[prefix <> effect_line(e, @flags, st)], st}

  defp path_item(%{kind: :target, item: nil, element: e}, prefix, st),
    do: {["#{prefix}#{name(e, st)}\t#{target_mark(st)}"], st}

  defp path_item(%{kind: :target, item: %{kind: :effect} = e}, prefix, st) do
    line = effect_line(e, @flags, st)
    {["#{prefix}#{line}\t#{target_mark(st)}"], st}
  end

  defp path_item(%{kind: :target, element: e}, prefix, st),
    do: {["#{prefix}#{name(e, st)}\t#{target_mark(st)}"], st}

  defp path_item(%{kind: :crossing} = c, prefix, st) do
    line = prefix <> effect_line(c.effect, @flags, st)

    {rest, st} =
      Enum.flat_map_reduce(c.paths, st, fn p, st ->
        {inner, st} = path_lines(p.items, prefix, st)

        {[
           "#{prefix}#{p.handler.link.type} #{st.label.(p.handler.element)}" <>
             handler_notes(p.handler, c.effect.later)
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

  defp path_item(%{kind: :unless} = u, prefix, st) do
    {inner, st} = path_lines(u.items, prefix, st)
    {["#{prefix}#{unless_text(u)}" | inner], st}
  end

  defp path_item(%{kind: :decision} = d, prefix, st),
    do:
      item_lines(
        d,
        %{@flags | possible: Map.get(d, :possible, false), callee: true},
        prefix,
        true,
        st
      )

  defp path_item(item, prefix, st),
    do:
      item_lines(
        item,
        %{@flags | callee: true},
        prefix,
        true,
        st
      )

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
      %{kind: kind} = c when kind in [:catch, :unless] -> musts(c.items)
      _ -> []
    end)
  end

  # What a branch that leaves the way does: its first effects, or how it
  # ends.
  defp exit_summary(branch, st) do
    effects =
      branch.items
      |> flatten(@flags)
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

  defp decision_key(d), do: {d.method.id, d.node, d[:round]}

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

    cond do
      # For the elements of a chain.
      stay == [] -> text
      "false" in stay and "true" not in stay -> "until #{text}"
      true -> "while #{text}"
    end
  end

  defp loop_text(%{line: line}, _full) when is_integer(line), do: "loop (line #{line})"
  defp loop_text(_l, _full), do: "loop"

  defp cut(text, max) do
    if String.length(text) > max, do: String.slice(text, 0, max - 1) <> "…", else: text
  end

  ## Summaries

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

      %{kind: kind} = c when kind in [:catch, :unless] ->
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
      %{kind: kind} = c when kind in [:call, :handler, :catch, :unless] -> effects(c.items)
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
      element.type == "function" -> st.label.(element)
      true -> Query.text(element.name)
    end
  end

  @doc "The text of a contract: its technology and name, such as `http POST /orders`."
  @spec contract(Element.t()) :: String.t()
  def contract(element) do
    case element.attributes["contract"] do
      %{"technology" => t} when is_binary(t) -> Query.text(t) <> " " <> display(element)
      _ -> Query.text(element.name)
    end
  end

  defp contract?(element), do: SdmapSpec.Contract.concept(element.type) != nil

  ## JSON

  @doc "The JSON result of `impact`."
  @spec impact_json(map(), pos_integer()) :: map()
  def impact_json(result, limit) do
    up =
      for t <- Enum.take(result.upstream.items, limit) do
        %{
          "entry" => Query.summary(t.entry),
          "self" => t.self,
          "called" => t.called,
          "via" => Enum.map(t.via, &Query.summary/1),
          "later" => later_json(t.later)
        }
        |> Map.merge(onward_json(Map.get(result, :back), :back, t.entry, limit))
      end

    effect = fn e ->
      %{
        "link" => e.link.type,
        "element" => Query.summary(e.element),
        "via" => Enum.map(e.via, &Query.summary/1),
        "through" => e.through && Query.summary(e.through),
        "possible" => e.possible,
        "conditional" => e.conditional,
        "any_order" => Map.get(e, :any_order, false),
        "later" => later_json(e.later)
      }
      |> Map.merge(Map.take(e.link.attributes, ["deferred"]))
    end

    across = Map.get(result, :across)

    down =
      for e <- Enum.take(result.downstream, limit) do
        Map.merge(effect.(e), onward_json(across, :across, e.element, limit))
      end

    repeated = Map.get(result, :repeated, [])
    same = Map.get(result, :same, [])

    entries = Map.get(result, :information, [])
    lifecycle = Map.get(result, :lifecycle, [])

    information =
      for i <- Enum.take(entries, limit) do
        %{
          "link" => i.link.type,
          "element" => Query.summary(i.element),
          "class" => Query.summary(i.class),
          "attributes" => i.link.attributes
        }
      end

    followed = across || Map.get(result, :back)

    Map.merge(if(followed, do: %{"map" => followed.map}, else: %{}), %{
      "element" => Query.summary(result.element),
      "starts" => Enum.map(Map.get(result, :starts, [result.element]), &Query.summary/1),
      "upstream" => up,
      "downstream" => down,
      "repeated" => repeated |> Enum.take(limit) |> Enum.map(effect),
      "same" => same |> Enum.take(limit) |> Enum.map(&same_json/1),
      "cut" => Map.get(result, :cut, false),
      "notes" => gaps_json(result, limit),
      "information" => information,
      "lifecycle" => Enum.map(lifecycle, &section_json(&1, limit)),
      "truncated" =>
        result.upstream.total > limit or
          [
            result.downstream,
            entries,
            repeated,
            same,
            Map.get(result, :gaps, [])
            | for(s <- lifecycle, items <- [s.items | Enum.map(s.items, & &1.items)], do: items)
          ]
          |> Enum.any?(&(length(&1) > limit))
    })
    |> Map.merge(unread_json(result))
  end

  defp same_json(%{through: through, as: as}),
    do: %{"through" => Query.summary(through), "as" => Query.summary(as)}

  # Only where some of what a map describes was not read.
  defp unread_json(%{unread: true}), do: %{"unread" => true}
  defp unread_json(_result), do: %{}

  @doc "When something happens (`t:SdmapReach.Concurrent.later/0`) in JSON; nil: at once."
  @spec later_json([String.t()]) :: String.t() | nil
  def later_json([]), do: nil
  def later_json(later), do: Enum.join(later, ", ")

  # Where the flow goes on in other maps from the contract of an effect
  # (`:across`), or comes from to that of a trigger (`:back`).
  defp onward_json(nil, _way, _contract, _limit), do: %{}

  defp onward_json(followed, way, contract, limit) do
    steps =
      for step <- Map.get(followed.onward, contract.id, []) do
        %{
          "map" => step.map,
          "contract" => %{"id" => step.id, "name" => step.name, "technology" => step.technology},
          "certain" => step.certain,
          "basis" => step.basis,
          "then" => then_json(step.then, way, limit)
        }
      end

    %{"across" => steps}
  end

  defp then_json(%{answer: answer} = followed, way, limit),
    do: impact_json(Map.put(answer, way, followed), limit)

  defp then_json(:above, _way, _limit), do: "above"
  defp then_json(:cut, _way, _limit), do: "cut"
  defp then_json({:error, _reason}, _way, _limit), do: "not_built"

  defp section_json(section, limit) do
    items = section.items |> Enum.take(limit) |> Enum.map(&report_json(&1, limit))
    %{"title" => section.title, "items" => items, "note" => section.note}
  end

  defp report_json(item, limit) do
    %{
      "text" => item.text,
      "entry" => item.entry && Query.summary(item.entry),
      "notes" => item.notes,
      "items" => item.items |> Enum.take(limit) |> Enum.map(&report_json(&1, limit))
    }
  end

  @doc "The JSON result of `path`."
  @spec path_json_result(map(), pos_integer()) :: map()
  def path_json_result(result, limit) do
    {paths, st} =
      Enum.map_reduce(Enum.take(result.paths, limit), state(nil, false), &path_json/2)

    %{
      "from" => Query.summary(result.from),
      "to" => Query.summary(result.to),
      "paths" => paths,
      "reverse" => result.reverse,
      "conditions" => conditions_json(st),
      "notes" => gaps_json(result, limit),
      "truncated" => length(result.paths) > limit
    }
  end

  defp path_json(p, st) do
    {items, st} = items_json(p.items, st)
    {handler, st} = if p.handler, do: item_json(p.handler, st), else: {nil, st}
    json = %{"handler" => handler, "items" => items}
    {if(p[:from], do: Map.put(json, "from", Query.summary(p.from)), else: json), st}
  end

  defp items_json(items, st), do: Enum.map_reduce(items, st, &item_json/2)

  defp among_json(json, nil), do: json
  defp among_json(json, among), do: Map.put(json, "among", among)

  defp item_json(%{kind: :effect} = e, st) do
    {receivers, st} = items_json(e.receivers, st)

    {%{
       "kind" => "effect",
       "link" => e.link.type,
       "element" => Query.summary(e.element),
       "via" => Query.summary(e.via),
       "possible" => e.possible,
       "later" => later_json(e.later),
       "receivers" => receivers,
       "unknown" => Map.get(e, :unknown, false)
     }
     |> among_json(Map.get(e, :among)), st}
  end

  defp item_json(%{kind: kind} = c, st) when kind in [:call, :handler] do
    {items, st} = items_json(c.items, st)

    {%{
       "kind" => Atom.to_string(kind),
       "link" => c.link.type,
       "element" => Query.summary(c.element),
       "possible" => c.possible,
       "unknown" => Map.get(c, :unknown, false),
       "later" => later_json(c.later),
       "items" => items
     }
     |> among_json(Aspects.among(c.link)), st}
  end

  defp item_json(%{kind: :start} = s, st) do
    {items, st} = items_json(s.items, st)
    {%{"kind" => "start", "element" => Query.summary(s.element), "items" => items}, st}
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
    {%{"kind" => "target", "element" => Query.summary(t.element), "item" => item}, st}
  end

  defp item_json(%{kind: :catch} = c, st) do
    {items, st} = items_json(c.items, st)
    {%{"kind" => "catch", "exception" => c.exception, "items" => items}, st}
  end

  defp item_json(%{kind: :unless} = u, st) do
    {items, st} = items_json(u.items, st)
    {%{"kind" => "unless", "exceptions" => u.exceptions, "items" => items}, st}
  end

  defp item_json(%{kind: :cut} = c, st),
    do: {%{"kind" => "cut", "reason" => Atom.to_string(c.reason)}, st}

  defp ends_json(nil), do: nil
  defp ends_json(ends), do: Atom.to_string(ends)

  defp conditions_json(st) do
    for d <- Enum.reverse(st.order) do
      %{
        "id" => Map.fetch!(st.ids, decision_key(d)),
        "method" => Query.summary(d.method),
        "node" => d.node,
        "line" => d.line,
        "condition" => d.condition,
        "computed" => d.computed,
        "loop" => d.kind == :loop or Map.has_key?(d, :stay)
      }
    end
  end
end

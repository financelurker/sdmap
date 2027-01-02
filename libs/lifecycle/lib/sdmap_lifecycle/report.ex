# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapLifecycle.Report do
  @moduledoc """
  What `usage` and `runs_after` of a map say, in words: the sections that
  every output shows for a dataset and for an entry.

  A dataset has `accesses` (which entry creates, updates, deletes or reads its
  records) and, for each field that holds one of a list of values, `values of
  <field>` (which entry takes it from which value to which). An entry has
  `runs after`: what has to be there before it can get to its end, which
  entries make it so, and what those need in turn.

  The way back of `runs after` goes through each entry once and names at most
  #{20} needs and #{5} entries for each, so its size does not depend on the
  map. What is left out is counted.

  More than #{5} lines on a dataset that differ only in the entry are one line
  with the entries below it (`group`). `brief/2` leaves out most of these.
  """

  alias SdmapReach.Words
  alias SdmapSdk.{Element, Link}

  @entries ~w(exposes listens handles offers)
  @max_needs 20
  @assumed "the data that has to be there first; assumes that the same id means the same record"
  @more_accesses "incomplete: more triggers may access it"
  @more_values "incomplete: more triggers may ask for it or set it"
  @max_entries 5
  @max_equal 5
  @shown_equal 3

  @typedoc """
  A line of a section: its `text` (`""` for none), the `entry` it is about or `nil`,
  `notes` on it, and the `items` below it. In a `group`, these are the entries that
  the line holds for.
  """
  @type item :: %{
          text: String.t(),
          entry: Element.t() | nil,
          notes: [String.t()],
          items: [item()],
          group: boolean()
        }

  @typedoc "A section: its title, its lines and what holds for all of them."
  @type section :: %{title: String.t(), items: [item()], note: String.t() | nil}

  @typedoc """
  What a report reads of the map: an element by its id, the links to an
  element, and the entries that bring about a need (`bringing/2`).
  """
  @type access :: %{
          element: (String.t() -> Element.t() | nil),
          incoming: (String.t() -> [Link.t()]),
          bringing: (map() -> {[item()], non_neg_integer()}),
          unread: boolean()
        }

  @doc "How to read a whole map, for a report on each of its elements."
  @spec access(%{String.t() => Element.t()}, [Link.t()]) :: access()
  def access(by_id, links) do
    entered = links |> Enum.filter(&(&1.type in @entries)) |> Enum.group_by(& &1.to)
    needs = for {_, links} <- entered, l <- links, need <- needs_of(l), uniq: true, do: need
    bringing = Map.new(needs, &{&1, bringing(&1, fn id -> by_id[id] end)})

    %{
      element: &by_id[&1],
      incoming: &Map.get(entered, &1, []),
      bringing: &Map.fetch!(bringing, &1),
      unread: by_id |> Map.values() |> Words.unread?()
    }
  end

  @doc "The sections for an element; none for one that the map says nothing of."
  @spec sections(Element.t(), access()) :: [section()]
  def sections(%Element{attributes: %{"usage" => usage}}, access) do
    fields = Map.get(usage, "fields", [])
    {named, others} = Enum.split_with(fields, &named?/1)

    accesses = accesses(Map.get(usage, "accesses", []), fields, access)

    [
      section("accesses", accesses, if(usage["more"], do: @more_accesses))
      | for f <- named do
          note = if f["more"], do: @more_values
          section("values of #{f["field"]}", values(f, access), note)
        end
    ] ++ unnamed(others)
  end

  def sections(element, access) do
    case needs(element.id, access) do
      [] ->
        []

      needs ->
        {items, _state} = needed(needs, %{left: @max_needs, seen: [element.id]}, access)
        [section("runs after", items, @assumed)]
    end
  end

  # Settings that the code only copies, such as from a request: many lines that say nothing.
  defp unnamed([]), do: []

  defp unnamed(fields) do
    names = Enum.map_join(fields, ", ", & &1["field"])
    [section("other values", [item("not listed, as the code names none: #{names}")], nil)]
  end

  # Whether something in the code names a value of the field, or may.
  defp named?(%{"more" => true}), do: true
  defp named?(field), do: value?(Map.delete(field, "field"))

  defp value?(%{"static" => _}), do: true
  defp value?(%{"constant" => _}), do: true
  defp value?(%{} = found), do: Enum.any?(found, fn {_, value} -> value?(value) end)
  defp value?(found) when is_list(found), do: Enum.any?(found, &value?/1)
  defp value?(_found), do: false

  @doc """
  Items with only the first #{@shown_equal} entries of each group; `command` says how to
  list the others.
  """
  @spec brief([item()], String.t()) :: [item()]
  def brief(items, command) do
    for item <- items do
      if item.group do
        {shown, left} = Enum.split(item.items, @shown_equal)
        more = item("… and #{length(left)} more, list them with #{command}")
        %{item | items: shown ++ [more]}
      else
        item
      end
    end
  end

  @doc """
  Items as the lines of a list. `text` escapes text of the map, `entry` names
  an entry.
  """
  @spec lines([item()], (String.t() -> String.t()), (Element.t() -> String.t()), String.t()) ::
          [String.t()]
  def lines(items, text, entry, indent \\ "") do
    Enum.flat_map(items, fn item ->
      named = if item.entry, do: entry.(item.entry), else: []
      colon = if item.entry && item.text != "", do: ": ", else: []
      notes = if item.notes == [], do: [], else: [" (", text.(Enum.join(item.notes, "; ")), ")"]
      line = IO.iodata_to_binary([indent, "- ", text.(item.text), colon, named, notes])
      [line | lines(item.items, text, entry, indent <> "  ")]
    end)
  end

  # A note on no lines is a line itself: outputs show no title without one.
  defp section(title, [], note) when note != nil, do: section(title, [item(note)], nil)
  defp section(title, items, note), do: %{title: title, items: items, note: note}

  defp item(text, entry \\ nil, notes \\ [], items \\ []),
    do: %{text: text, entry: entry, notes: notes, items: items, group: false}

  # ---- A dataset ----

  @operations ~w(create update delete read)

  defp accesses(accesses, fields, access) do
    writing = for %{"operations" => kinds, "entry" => e} <- accesses, kinds != ["read"], do: e
    writing = MapSet.new(writing)

    unsaved =
      for %{"field" => field, "open" => open} <- fields,
          %{"reason" => "unsaved", "entry" => entry} = o <- open,
          not MapSet.member?(writing, entry),
          do: {entry, item("sets #{field} to #{any_of(o["sets"])}, but #{because(o, access)}")}

    unsaved = Enum.group_by(unsaved, &elem(&1, 0), &elem(&1, 1))

    for %{"operations" => kinds, "entry" => entry} = a <- accesses do
      known = Enum.filter(@operations, &(&1 in kinds))
      rank = Enum.find_index(@operations, &(&1 in kinds)) || length(@operations)
      text = if known == [], do: "writes, kind not known", else: Enum.join(known, " or ")
      below = Map.get(unsaved, entry, [])
      {{rank, -length(known)}, item(text, access.element.(entry), possible(a, access), below)}
    end
    |> sorted()
  end

  defp values(field, access) do
    changes = Map.get(field, "changes", [])

    {unsaved, open} =
      field |> Map.get("open", []) |> Enum.split_with(&(&1["reason"] == "unsaved"))

    unsaved = Enum.group_by(unsaved, & &1["entry"])
    # A change from a value tells already that the entry needs it.
    changing = MapSet.new(changes, &{&1["entry"], &1["from"]})

    needs =
      for %{"entry" => entry} = need <- Map.get(field, "needs", []),
          Map.has_key?(unsaved, entry) or
            not Enum.all?(need["in"] || [nil], &MapSet.member?(changing, {entry, &1})),
          do: need

    needing = MapSet.new(needs, & &1["entry"])
    alone = for {entry, all} <- unsaved, not MapSet.member?(needing, entry), o <- all, do: o

    sorted(
      Enum.map(changes, &changed(&1, access)) ++
        Enum.map(needs, &needed_value(&1, Map.get(unsaved, &1["entry"], []), access)) ++
        Enum.map(alone, &{{5, false}, item(not_saved(&1, access), named(&1, access))}) ++
        Enum.map(open, &{{6, false}, opened(&1, access)})
    )
  end

  # Many entries of which the same holds: one line, where the first of them stood.
  defp grouped(items) do
    equal = Enum.group_by(items, &alike/1, & &1.entry)
    many = for {%{items: []} = line, entries} <- equal, length(entries) > @max_equal, do: line
    many = MapSet.new(many)

    {lines, _told} =
      Enum.flat_map_reduce(items, MapSet.new(), fn item, told ->
        line = alike(item)

        cond do
          line not in many -> {[item], told}
          line in told -> {[], told}
          true -> {[of_all(line, equal[line])], MapSet.put(told, line)}
        end
      end)

    lines
  end

  defp alike(item), do: %{item | entry: nil}
  defp of_all(line, entries), do: %{line | items: Enum.map(entries, &item("", &1)), group: true}

  defp changed(%{"from" => from, "to" => to} = change, access) do
    {rank, after_} =
      case {from, to} do
        {_, %{"absent" => true}} -> {3, "(deleted)"}
        {%{"absent" => true}, _} -> {0, value(to)}
        _ -> {1, value(to)}
      end

    text = "#{before(from)} → #{after_}"
    known? = not Map.has_key?(from, "any")
    {{rank, known?}, item(text, named(change, access), possible(change, access))}
  end

  defp needed_value(need, unsaved, access) do
    below = for o <- unsaved, do: item(not_saved(o, access))
    {{4, false}, item("needs #{wanted(need)}", named(need, access), [], below)}
  end

  defp opened(open, access) do
    asks = if open["asks"], do: ["asks for #{any_of(open["asks"])}"], else: []
    sets = if open["sets"], do: ["sets #{any_of(open["sets"])}"], else: []
    item(Enum.join(asks ++ sets, ", "), named(open, access), [because(open, access)])
  end

  defp not_saved(o, access),
    do: "sets #{any_of(o["sets"])} on the object, but #{because(o, access)}"

  defp sorted(ranked) do
    ranked
    |> Enum.sort_by(fn {rank, i} -> {rank, i.text, i.entry.name, i.entry.id, i.notes} end)
    |> Enum.map(&elem(&1, 1))
    |> grouped()
  end

  defp named(%{"entry" => entry}, access), do: access.element.(entry)

  # ---- What an entry runs after ----

  # What the entry needs, and whether each of the methods behind it does.
  defp needs(entry, access) do
    links = Enum.filter(access.incoming.(entry), &(&1.type in @entries))

    links
    |> Enum.flat_map(&needs_of/1)
    |> Enum.frequencies()
    |> Enum.sort()
    |> Enum.map(fn {need, count} -> {need, count == length(links)} end)
  end

  defp needs_of(link), do: Map.get(link.attributes, "runs_after", [])

  # First all needs of an entry, then what those entries need that bring them
  # about, so that the bound cuts what is farthest.
  defp needed(needs, state, access) do
    {shown, cut} = Enum.split(needs, state.left)
    state = %{state | left: state.left - length(shown)}

    {items, state} =
      Enum.map_reduce(shown, state, fn {need, sure?}, state ->
        {found, more} = access.bringing.(need)
        {found, state} = Enum.map_reduce(found, state, &before_it(&1, &2, access))
        {need_item(need, sure?, found, more, access), state}
      end)

    {items ++ more(length(cut)), state}
  end

  defp before_it(%{entry: %{id: id}} = item, state, access) do
    case needs(id, access) do
      [] ->
        {item, state}

      needs ->
        if id in state.seen do
          {%{item | notes: item.notes ++ ["repeated"]}, state}
        else
          {below, state} = needed(needs, %{state | seen: [id | state.seen]}, access)
          {%{item | items: below}, state}
        end
    end
  end

  defp need_item(need, sure?, found, more, access) do
    text = "#{access.element.(need["dataset"]).name}#{field_text(need)}"
    notes = if sure?, do: [], else: ["possible"]

    case found do
      [] ->
        verb = if need["field"], do: "sets", else: "creates"
        none = Words.about_all("no entry in the map #{verb} it", access.unread)
        item("#{text}: #{none}", nil, notes)

      [one] when more == 0 ->
        %{one | text: text, notes: notes ++ one.notes}

      _ ->
        item(text <> ", by one of", nil, notes, found ++ more(more))
    end
  end

  defp field_text(%{"field" => field, "in" => values}), do: ".#{field} = #{any_of(values)}"

  defp field_text(%{"field" => field, "not_in" => values}),
    do: ".#{field} is not #{any_of(values)}"

  defp field_text(_need), do: " exists"

  defp more(0), do: []
  defp more(n), do: [item("… and #{n} more")]

  @doc """
  The entries that bring about a need of `runs_after`, those that surely do
  first, up to #{@max_entries}, and how many more there are.
  """
  @spec bringing(map(), (String.t() -> Element.t() | nil)) :: {[item()], non_neg_integer()}
  def bringing(%{"dataset" => dataset} = need, element) do
    access = %{element: element}
    usage = element.(dataset).attributes["usage"] || %{}

    found =
      case need["field"] do
        nil -> Enum.flat_map(Map.get(usage, "accesses", []), &creating(&1, access))
        field -> usage |> field(field) |> Enum.flat_map(&setting(&1, need, access))
      end
      |> Enum.sort()
      |> Enum.uniq_by(fn {_rank, entry, _notes} -> entry end)

    {shown, more} = Enum.split(found, @max_entries)
    {for({_, entry, notes} <- shown, do: item("", element.(entry), notes)), length(more)}
  end

  defp field(usage, name) do
    found = Enum.find(Map.get(usage, "fields", []), %{}, &(&1["field"] == name))
    Map.get(found, "changes", []) ++ Map.get(found, "open", [])
  end

  defp creating(%{"operations" => []} = a, _access),
    do: [{2, a["entry"], ["writes, kind not known"]}]

  defp creating(%{"operations" => kinds} = a, access),
    do: if("create" in kinds, do: [ranked(a, access)], else: [])

  defp setting(%{"to" => %{"absent" => true}}, _need, _access), do: []

  defp setting(%{"to" => to} = change, need, access) do
    cond do
      to["unknown"] -> [{3, change["entry"], ["sets a value that is not known"]}]
      brings?(to, need) -> [ranked(change, access)]
      true -> []
    end
  end

  defp setting(%{"sets" => sets} = open, need, access) do
    cond do
      Enum.any?(sets, &brings?(&1, need)) and open["reason"] == "unsaved" ->
        [{2, open["entry"], ["but " <> because(open, access)]}]

      Enum.any?(sets, &brings?(&1, need)) ->
        [{1, open["entry"], ["possible: " <> because(open, access)]}]

      %{"unknown" => true} in sets ->
        [{3, open["entry"], ["sets a value that is not known"]}]

      true ->
        []
    end
  end

  defp setting(_asks_only, _need, _access), do: []

  defp brings?(value, %{"in" => values}), do: value in values
  defp brings?(%{"unknown" => true}, _need), do: false
  defp brings?(value, %{"not_in" => values}), do: value not in values

  defp ranked(found, access) do
    case possible(found, access) do
      [] -> {0, found["entry"], []}
      notes -> {1, found["entry"], notes}
    end
  end

  # ---- Words ----

  defp before(%{"absent" => true}), do: "(new)"
  defp before(%{"any" => true, "except" => values}), do: "any but #{any_of(values)}"
  defp before(%{"any" => true}), do: "any"
  defp before(value), do: value(value)

  defp wanted(%{"in" => values}), do: any_of(values)
  defp wanted(%{"not_in" => values}), do: "any but #{any_of(values)}"

  defp any_of(values), do: Enum.map_join(values, " or ", &value/1)

  defp value(%{"static" => name, "same" => others}),
    do: Enum.map_join([name | others], " or ", &value(%{"static" => &1}))

  defp value(%{"static" => name}), do: name |> String.split("#") |> List.last()
  defp value(%{"constant" => text}), do: text
  defp value(_unknown), do: "(not known)"

  defp possible(found, access), do: runs(found, access) ++ stays(found, access)

  defp runs(%{"runs" => "possible", "reason" => _} = found, access),
    do: ["possible: " <> because(found, access)]

  defp runs(%{"runs" => "possible"}, _access), do: ["possible"]
  defp runs(_found, _access), do: []

  defp stays(%{"stays" => _, "reason" => "rejected"}, _access), do: ["what was written stays"]

  defp stays(%{"stays" => at}, access),
    do: ["stays even if an error follows" <> place(at, access)]

  defp stays(_found, _access), do: []

  @reasons %{
    "calls" => "code runs beside it, such as a lambda or an aspect",
    "catch" => "an exception on the way may be caught",
    "condition" => "it depends on a condition that the map does not tell",
    "dispatch" => "the map does not tell which method the call runs",
    "loop" => "in a loop",
    "object" => "the map does not tell which record",
    "outside" => "code outside the map gets the object",
    "transaction" => "in a transaction that only reads or may be rolled back",
    "recursion" => "the code calls itself",
    "rejected" => "an error always follows",
    "size" => "the code is too large to follow",
    "unsaved" => "no save of this value was found"
  }

  defp because(%{"reason" => reason} = found, access),
    do: Map.get(@reasons, reason, reason) <> place(found["at"], access)

  # The file and line, or else the function.
  defp place(%{"function" => id} = at, access) do
    function = access.element.(id)
    unit = function && function.parent && access.element.(function.parent)

    case {unit && unit.attributes["source_file"], at["line"], function} do
      {_, _, nil} -> ""
      {file, line, _} when is_binary(file) and is_integer(line) -> ", #{file}:#{line}"
      _ -> ", in #{if unit, do: unit.name <> "."}#{function.name}"
    end
  end

  defp place(nil, _access), do: ""
end

# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapReach.Words do
  @moduledoc """
  The conditions of a control flow in words, for people: those of its
  blocks (`SdmapReach.Blocks`) and the ways of its decisions.
  """

  alias SdmapReach.{Concurrent, Condition, Transaction}
  alias SdmapSdk.{Element, Link}

  # How many decisions the text of a condition names.
  @words 4

  @doc """
  Whether some of what the map describes could not be read (attribute `unread` of an
  artifact). It may then hold what is missed elsewhere, so that nothing said about the
  whole map is certain.
  """
  @spec unread?([Element.t()]) :: boolean()
  def unread?(elements),
    do: Enum.any?(elements, &(&1.type == "artifact" and is_map_key(&1.attributes, "unread")))

  @doc """
  What an output says about the whole map, such as `no provider in the map`: only
  possible if some of it was not read (`unread?/1`).
  """
  @spec about_all(String.t(), boolean()) :: String.t()
  def about_all(text, unread?), do: if(unread?, do: "possibly " <> text, else: text)

  @doc """
  What an output says where a flow ends, as no code receives what a link of `type` sends
  (`requests` or `publishes`): a message has no listener and a request no provider, `where`
  the output looked for one. Only possible if some of it was not read (`unread?/1`).
  """
  @spec unserved(String.t(), boolean(), String.t()) :: String.t()
  def unserved(type, unread?, where \\ "in the map") do
    receiver = if type == "publishes", do: "listener", else: "provider"
    about_all("no #{receiver} #{where}", unread?)
  end

  @doc """
  A condition of a block in words, for the `nodes` of its flow: what has to
  hold, such as `a() or b()`, with `…` for what is more than
  #{@words} decisions. `nil` if the condition has too many decisions.
  """
  @spec text(Condition.t(), [map()]) :: String.t() | nil
  def text(unknown, _nodes) when unknown in [:unknown, false], do: nil
  def text(true, _nodes), do: "always"

  def text(condition, nodes) do
    {text, _kind, _left} = words(condition, List.to_tuple(nodes), @words)
    text
  end

  # With whether `and` or `or` joins it, and how many decisions may follow.
  defp words(_condition, _nodes, 0), do: {"…", nil, 0}

  defp words({{_place, unit}, all, _size, ways}, nodes, left) do
    groups =
      ways
      |> Enum.group_by(&elem(&1, 1), &elem(&1, 0))
      |> Enum.map(fn {c, on} -> {c, {unit, on, all}} end)
      |> Enum.sort_by(fn {c, {_, on, _}} -> {c != true, on} end)

    never? = map_size(ways) < tuple_size(all)

    case groups do
      [{true, on}] ->
        Tuple.insert_at(literals(on, nodes), 2, left - 1)

      [{c, on}] ->
        {text, kind, left} = words(c, nodes, left - 1)
        {both(literals(on, nodes), {text, kind}), :and, left}

      # What holds on some ways anyway needs no "or not" for the others.
      [{true, on}, {c, _others}] when not never? ->
        {text, kind, left} = words(c, nodes, left - 1)
        {either(literals(on, nodes), {text, kind}), :or, left}

      _ ->
        Enum.reduce(groups, {nil, :or, left - 1}, &one_more(&1, &2, nodes))
    end
  end

  defp one_more({condition, on}, {text, _kind, left}, nodes) do
    {part, left} = way(condition, literals(on, nodes), nodes, left)
    {if(text, do: either({text, :or}, part), else: elem(part, 0)), :or, left}
  end

  defp way(true, first, _nodes, left), do: {first, left}

  defp way(condition, first, nodes, left) do
    {text, kind, left} = words(condition, nodes, left)
    {{both(first, {text, kind}), :and}, left}
  end

  defp both(a, b), do: "#{within(a, :or)} and #{within(b, :or)}"
  defp either(a, b), do: "#{within(a, :and)} or #{within(b, :and)}"

  defp within({text, kind}, kind), do: "(#{text})"
  defp within({text, _kind}, _other), do: text

  # Of many cases, those that are left out.
  defp literals({unit, ways, all}, nodes) do
    others = Tuple.to_list(all) -- ways

    if length(ways) > 2 and length(others) in 1..2 and not Enum.any?(others, &(&1 == "default")) do
      {text, _kind} = literals({unit, others, {}}, nodes)
      {"not (#{text})", nil}
    else
      texts = ways |> Enum.sort() |> Enum.map(&literal(unit, &1, nodes)) |> Enum.uniq()
      {shown, more} = Enum.split(texts, @words)
      shown = if more == [], do: shown, else: shown ++ ["…"]
      {Enum.join(shown, " or "), if(match?([_], texts), do: nil, else: :or)}
    end
  end

  defp literal(_unit, {:caught, names, _handler}, _nodes),
    do: "#{caught(names)} is thrown"

  defp literal(_unit, :next, _nodes), do: "no exception is thrown"
  defp literal(_unit, {:left, _to, true}, _nodes), do: "no exception is thrown"

  defp literal(_unit, {:left, _to, condition}, nodes),
    do: text(condition, Tuple.to_list(nodes)) || "it goes on there"

  defp literal(unit, guard, nodes) do
    node = elem(nodes, unit)

    case {guard(node, guard), node["line"]} do
      {nil, line} when is_integer(line) -> "a condition on line #{line} holds"
      {nil, _line} -> "a condition holds"
      {text, _line} -> text
    end
  end

  @doc """
  When the listener of a `listens` link runs, if not just as the message comes: after
  which step of the sender's transaction, and under which condition as the code has it.

      iex> attributes = %{"phase" => "after_commit", "condition" => "#order.paid"}
      iex> SdmapReach.Words.received(SdmapSdk.Link.new("listens", "a", "b", attributes))
      ["after commit", "if #order.paid"]
      iex> attributes = %{"phase" => "after_commit", "fallback" => true}
      iex> SdmapReach.Words.received(SdmapSdk.Link.new("listens", "a", "b", attributes))
      ["after commit or at once without a transaction"]
  """
  @spec received(Link.t()) :: [String.t()]
  def received(%Link{type: "listens", attributes: attributes}),
    do: at_end(later(List.wrap(attributes["phase"])), attributes) ++ only_if(attributes)

  def received(_link), do: []

  defp at_end([phase | thread], %{"fallback" => true}),
    do: [phase <> " or at once without a transaction" | thread]

  defp at_end(phases, _attributes), do: phases

  @doc "What an event says whose listeners run in `:any` order (`SdmapReach.Transaction.order/1`)."
  @spec any_order() :: String.t()
  def any_order, do: "listeners in any order"

  @doc """
  When what waits for an event called `name` runs, by how often the code sends it: the
  kind of its block, and the words; `nil` if it surely does.
  """
  @spec sent(Transaction.often(), String.t()) :: {String.t(), String.t()} | nil
  def sent(:once, _name), do: nil
  def sent(:sometimes, name), do: {"opt", "if #{name} was sent"}
  def sent(:each, name), do: {"loop", "for each #{name} sent"}

  @stores %{"reads" => "read", "writes" => "write", "requires" => "require", "uses" => "use"}

  @doc """
  What code does with data or a setting, or with what people use, along `link`, and when
  data is stored if not there (`SdmapReach.stored/1`); `nil` for a request or a message.

      iex> SdmapReach.Words.does(SdmapSdk.Link.new("reads", "a", "b"))
      "read"
  """
  @spec does(Link.t()) :: String.t() | nil
  def does(%Link{type: type} = link) when is_map_key(@stores, type) do
    later = SdmapReach.stored(link)
    @stores[type] <> if later, do: " (#{later})", else: ""
  end

  def does(_link), do: nil

  @doc "What a step says behind which a bound leaves out what follows."
  @spec deeper() :: String.t()
  def deeper, do: "goes on, not shown"

  @doc """
  As `received/1`, and whether the sender does not wait: for a reader that does not see
  that in the kind of an arrow.

      iex> SdmapReach.Words.arrives(SdmapSdk.Link.new("listens", "a", "b", %{}))
      ["asynchronous"]
      iex> attributes = %{"phase" => "after_commit", "fallback" => true, "synchronous" => false}
      iex> SdmapReach.Words.arrives(SdmapSdk.Link.new("listens", "a", "b", attributes))
      ["after commit or at once without a transaction", "asynchronous"]
  """
  @spec arrives(Link.t()) :: [String.t()]
  def arrives(%Link{attributes: attributes} = link),
    do:
      at_end(later(Concurrent.later(link)), attributes) ++
        if(link.type == "listens", do: only_if(attributes), else: [])

  defp only_if(attributes),
    do: for(condition <- List.wrap(attributes["condition"]), do: "if #{condition}")

  @doc "The words for when something happens, in the order of the way there."
  @spec later(Concurrent.later()) :: [String.t()]
  def later(later), do: Enum.map(later, &String.replace(&1, "_", " "))

  @doc "The exceptions that a `catch` names in words; `any` is any."
  @spec caught([String.t()]) :: String.t()
  def caught(names),
    do: if("any" in names, do: "an exception", else: Enum.join(names, " or "))

  @doc """
  What holds where the decision `node` goes the way `guard`, such as
  `not (order == null)`, or `more()` for a `!more()` that does not hold. A
  condition the analyzer could not name is still told apart by its line and
  its way; `nil` if it has no line either.

      iex> SdmapReach.Words.guard(%{"condition" => "!more()"}, "false")
      "more()"
      iex> SdmapReach.Words.guard(%{"condition" => "order == null"}, "false")
      "not (order == null)"
  """
  @spec guard(map(), String.t()) :: String.t() | nil
  def guard(%{"computed" => true, "line" => line}, guard) do
    case guard do
      "true" -> "the condition on line #{line} holds"
      "false" -> "the condition on line #{line} fails"
      "default" -> "the value on line #{line} is none of the cases"
      "case " <> values -> "the value on line #{line} is #{values}"
      _ -> nil
    end
  end

  def guard(%{"condition" => condition}, guard) when is_binary(condition) do
    case guard do
      "true" -> condition
      "false" -> negated(condition)
      "default" -> "#{condition} is none of the cases"
      "case " <> values -> "#{condition} is #{values}"
      _ -> nil
    end
  end

  def guard(_node, _guard), do: nil

  # Only of one name or call: in `!a == b` the `!` is not all there is.
  defp negated(condition) do
    case Regex.run(~r/^!([\w.$]+(?:\([^()]*\))?)$/u, condition) do
      [_, positive | _] -> positive
      nil -> "not (#{condition})"
    end
  end
end

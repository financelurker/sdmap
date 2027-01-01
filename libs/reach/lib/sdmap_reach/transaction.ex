# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapReach.Transaction do
  @moduledoc """
  When the listeners of an event run: where a transaction ends, for diagrams that show steps
  in the order in which they run, and whether the order between them is open.

  A listener whose `listens` link has a `phase` runs neither when the event is sent nor
  behind the method that sends it, but where the transaction ends: behind the outermost call
  that runs in it. Those before the commit come first. Code in another thread or on the other
  side of a request has none of the caller's transaction. What a listener with a phase does
  depends on the flow (`settle/2`): in a transaction it waits for the end, and without one its
  `fallback` says whether it runs at once or not at all.

  A reader that goes through the steps of an entry keeps a `t:within/0`: it `enter/2`s and
  `leave/3`s each call, says which steps the code does only sometimes or again and again
  (`under/2`), and gives what waits to `wait/4`. `leave/3` gives that back where it runs.
  """

  alias SdmapReach.Concurrent
  alias SdmapSdk.{Element, Link}

  @typedoc """
  What a call does with the transaction of its caller: `:joins` it, or begins one if there
  is none, begins its `:own`, or runs in `:none`. `nil` if nothing round it says so.
  """
  @type scope :: :joins | :own | :none | nil

  @doc """
  What a call does with the transaction, by the links of the code that intercepts it, each with
  the element of that code, and by its own, if code begins a transaction with it.

      iex> code = SdmapSdk.Element.new("function", "a", "aspect", attributes: %{"aspect" => %{"concerns" => ["transaction"]}})
      iex> link = &SdmapSdk.Link.new("intercepts", code.id, "b", &1)
      iex> own = %{"transaction" => %{"propagation" => "requires_new"}}
      iex> SdmapReach.Transaction.scope([{link.(own), code}])
      :own
      iex> SdmapReach.Transaction.scope([{link.(%{}), code}])
      :joins
      iex> SdmapReach.Transaction.scope([{SdmapSdk.Link.new("calls", "a", "b", own), nil}])
      :own
      iex> SdmapReach.Transaction.scope([])
      nil
  """
  @spec scope([{Link.t(), Element.t() | nil}]) :: scope()
  def scope(links) do
    case for({link, code} <- links, begins?(link, code), do: link.attributes["transaction"]) do
      [] -> nil
      [%{"propagation" => "requires_new"} | _] -> :own
      [%{"propagation" => p} | _] when p in ["not_supported", "never"] -> :none
      [%{"propagation" => "supports"} | _] -> nil
      _ -> :joins
    end
  end

  defp begins?(%{attributes: %{"transaction" => %{}}}, _code), do: true

  defp begins?(_link, %{attributes: %{"aspect" => %{"concerns" => concerns}}}),
    do: "transaction" in concerns

  defp begins?(_link, _code), do: false

  @typedoc """
  The transaction that a step runs in: how often the step runs within it, and what waits for
  its end, the last first. `:none` if it surely runs in none, `nil` if the reader does not know
  one, as what calls the code may have begun it.
  """
  @type within(step) ::
          %{often: often(), waiting: [{:before | :behind, often(), step}]} | :none | nil

  @typedoc "Whether a step surely runs (once), only sometimes, or again and again."
  @type often :: :once | :sometimes | :each

  @doc """
  The transaction that a call with this scope runs in, from that of its caller.

      iex> alias SdmapReach.Transaction
      iex> caller = Transaction.enter(nil, :joins)
      iex> caller = Transaction.wait(caller, :behind, :listener, nil)
      iex> Transaction.enter(caller, :joins) == caller
      true
      iex> Transaction.leave(nil, :joins, caller)
      {[once: :listener], nil}
  """
  @spec enter(within(step), scope()) :: within(step) when step: term()
  def enter(_within, :none), do: :none

  def enter(within, scope),
    do: if(opens?(scope, within), do: %{often: :once, waiting: []}, else: within)

  @doc "Whether a call with this scope begins a transaction, by that of its caller."
  @spec opens?(scope(), within(term())) :: boolean()
  def opens?(scope, within), do: scope == :own or (scope == :joins and not is_map(within))

  @doc """
  The transaction of an entry, by the link of its code to what starts it: a request, a clock or
  a thread of its own comes with none, and of a message the map does not tell.
  """
  @spec entered(Link.t() | nil) :: :none | nil
  def entered(%Link{type: type}) when type in ["exposes", "handles"], do: :none
  def entered(%Link{type: "listens", attributes: %{"synchronous" => false}}), do: :none
  def entered(_link), do: nil

  @doc """
  The steps that run behind a call with this scope, since its transaction ends there, in
  their order, each with how often it runs, and the transaction of the caller. `left` is that
  of the call once all its steps are done.
  """
  @spec leave(within(step), scope(), within(step)) :: {[{often(), step}], within(step)}
        when step: term()
  def leave(within, scope, left) do
    cond do
      opens?(scope, within) ->
        {left.waiting |> Enum.reverse() |> in_order(), within}

      scope == :none ->
        {[], within}

      true ->
        {[], left}
    end
  end

  defp in_order(waiting) do
    {before, behind} = Enum.split_with(waiting, &(elem(&1, 0) == :before))
    for {_at, often, step} <- before ++ behind, do: {often, step}
  end

  @doc """
  The transaction for steps that the code does only `:sometimes`, or for `:each` of several.
  """
  @spec under(within(step), often()) :: within(step) when step: term()
  def under(within, _often) when not is_map(within), do: within
  def under(%{often: :each} = within, _often), do: within
  def under(within, :once), do: within
  def under(within, often), do: %{within | often: often}

  @doc "The transaction `within` once the steps are done that ran `under/2` something in it."
  @spec back(within(step), within(step)) :: within(step) when step: term()
  def back(within, left) when not is_map(within) or not is_map(left), do: within
  def back(within, left), do: %{left | often: within.often}

  @doc """
  The transaction in which what waits for the end of `within` runs itself: still this one
  before the commit, and none behind it.
  """
  @spec waiting(within(step), :before | :behind) :: within(step) when step: term()
  def waiting(within, :before), do: %{within | waiting: []}
  def waiting(_within, :behind), do: :none

  @doc """
  The transaction `within` with a `step` that waits for its end, and behind that what this
  one sends itself that waits (`left`, the transaction of `waiting/2` once the step is done).
  """
  @spec wait(within(step), :before | :behind, step, within(step)) :: within(step)
        when step: term()
  def wait(within, at, step, left) do
    more = if is_map(left), do: left.waiting, else: []
    %{within | waiting: more ++ [{at, within.often, step} | within.waiting]}
  end

  @doc """
  When the listener of a `listens` link runs for an event that is sent in the transaction
  `within`, and the link as it holds there: at the end (`end_of/1`), `:now`, or `:never`, as
  there is no transaction to wait for. `nil` if the reader does not know.

      iex> link = SdmapSdk.Link.new("listens", "a", "event", %{"phase" => "after_commit", "fallback" => false, "runs" => "possible"})
      iex> alias SdmapReach.Transaction
      iex> {:behind, %{attributes: attributes}} = Transaction.settle(link, Transaction.enter(nil, :joins))
      iex> attributes
      %{"phase" => "after_commit"}
      iex> Transaction.settle(link, :none) == {:never, link}
      true
      iex> Transaction.settle(link, nil) == {nil, link}
      true
  """
  @spec settle(Link.t(), within(term())) :: {:now | :before | :behind | :never | nil, Link.t()}
  def settle(%Link{attributes: a} = link, within) do
    at = end_of(link)

    case {within, a["fallback"]} do
      _ when at == nil -> {:now, link}
      {%{}, nil} -> {at, link}
      {%{}, _told} -> {at, without(link, ["runs", "fallback"])}
      {:none, true} -> {:now, without(link, ["runs", "phase", "fallback"])}
      {:none, false} -> {:never, link}
      _ -> {nil, link}
    end
  end

  @doc """
  The link of a listener as it holds for what is sent to the contract with this id: what it
  says of the senders (`fallback`) holds only for its own, not for one that matches.

      iex> link = SdmapSdk.Link.new("listens", "a", "event", %{"phase" => "after_commit", "fallback" => true})
      iex> SdmapReach.Transaction.heard(link, "event") == link
      true
      iex> SdmapReach.Transaction.heard(link, "other").attributes
      %{"phase" => "after_commit"}
  """
  @spec heard(Link.t(), String.t()) :: Link.t()
  def heard(%Link{to: id} = link, id), do: link
  def heard(link, _id), do: without(link, ["fallback"])

  defp without(link, keys), do: %{link | attributes: Map.drop(link.attributes, keys)}

  @doc """
  Whether a listener runs before the end of the sender's transaction, or behind it; `nil` if
  it does not wait for that.
  """
  @spec end_of(Link.t()) :: :before | :behind | nil
  def end_of(%Link{type: "listens", attributes: %{"phase" => "before_commit"}}), do: :before
  def end_of(%Link{type: "listens", attributes: %{"phase" => _}}), do: :behind
  def end_of(_link), do: nil

  @typedoc """
  Listeners that run at the same moment: `:now` as the event is sent, in a `phase` of the
  transaction, or `:beside` the sender in a thread of their own; one after another in this
  order if it is `:fixed`, or in `:any`.
  """
  @type group :: {:now | String.t() | :beside, :fixed | :any, [Link.t(), ...]}

  @doc """
  The listeners of one event, all of which get it, by when they run; `nil` if the map does
  not tell whether all of them do, as with a message broker, which may give a message to one
  of several. Those with a thread of their own are each in a group of its own.

      iex> listens = &SdmapSdk.Link.new("listens", &1, "event", &2)
      iex> [a, b, c] = [listens.("a", %{"synchronous" => true}), listens.("b", %{"synchronous" => true}), listens.("c", %{"phase" => "after_commit"})]
      iex> SdmapReach.Transaction.groups([a, b, c]) == [{:now, :any, [a, b]}, {"after_commit", :fixed, [c]}]
      true
      iex> SdmapReach.Transaction.groups([a, listens.("d", %{})])
      nil
  """
  @spec groups([Link.t()]) :: [group()] | nil
  def groups(listens) do
    if listens != [] and Enum.all?(listens, &told?/1) do
      listens
      |> Enum.group_by(&moment/1)
      |> Enum.sort_by(fn {{rank, _}, _} -> rank end)
      |> Enum.map(&group/1)
    end
  end

  defp group({{_, {:beside, _from}}, listens}), do: {:beside, :fixed, listens}

  defp group({{_, moment}, listens}),
    do: {moment, if(any_order?(listens), do: :any, else: :fixed), listens}

  defp told?(%Link{type: type, attributes: a}),
    do: type == "listens" and (is_boolean(a["synchronous"]) or is_binary(a["phase"]))

  # When a listener runs, with its place in the order of all of these.
  defp moment(%Link{from: from, attributes: a} = link) do
    cond do
      a["synchronous"] == false -> {{3, from}, {:beside, from}}
      end_of(link) == :before -> {{1, ""}, a["phase"]}
      end_of(link) == :behind -> {{2, a["phase"]}, a["phase"]}
      true -> {{0, ""}, :now}
    end
  end

  @doc """
  In which order the listeners of one event run: `:fixed` one after another, or in `:any`
  order, as two run at the same moment and no `precedence` says which one first; `nil` if
  some have a thread of their own and run beside the others anyway.

      iex> listens = &SdmapSdk.Link.new("listens", &1, "event", &2)
      iex> at_once = %{"synchronous" => true}
      iex> SdmapReach.Transaction.order([listens.("a", at_once), listens.("b", at_once)])
      :any
      iex> late = %{"phase" => "after_commit"}
      iex> SdmapReach.Transaction.order([listens.("a", at_once), listens.("b", late)])
      :fixed
      iex> first = &Map.put(at_once, "precedence", &1)
      iex> SdmapReach.Transaction.order([listens.("a", first.(1)), listens.("b", first.(2))])
      :fixed
      iex> SdmapReach.Transaction.order([listens.("a", at_once), listens.("b", %{})])
      nil
  """
  @spec order([Link.t()]) :: :any | :fixed | nil
  def order(listens) do
    in_turn = Enum.filter(listens, &in_turn?/1)

    cond do
      in_turn |> Enum.group_by(& &1.attributes["phase"]) |> Enum.any?(&any_order?(elem(&1, 1))) ->
        :any

      length(in_turn) == length(listens) ->
        :fixed

      true ->
        nil
    end
  end

  # Whether several that run at the same moment in one thread have no order.
  defp any_order?(listens) do
    given = for %Link{attributes: a} <- listens, do: a["precedence"]
    match?([_, _ | _], given) and (nil in given or given != Enum.uniq(given))
  end

  # Whether nothing else of the event runs beside this one.
  defp in_turn?(%Link{type: type, attributes: a} = l) do
    type == "listens" and
      (Concurrent.at_once?(l) or (a["phase"] != nil and a["synchronous"] != false))
  end
end

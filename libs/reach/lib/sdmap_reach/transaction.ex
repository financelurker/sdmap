# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapReach.Transaction do
  @moduledoc """
  When the listeners of an event run: where a transaction ends, for diagrams that show steps
  in the order in which they run, and whether the order between them is open.

  A listener whose `listens` link has a `phase` runs neither when the event is sent nor
  behind the method that sends it, but where the transaction ends: behind the outermost call
  that runs in it. Those before the commit come first.
  """

  alias SdmapReach.Concurrent
  alias SdmapSdk.{Element, Link}

  @typedoc """
  What a call does with the transaction of its caller: `:joins` it, or begins one if there
  is none, begins its `:own`, or runs in `:none`. `nil` if nothing round it says so.
  """
  @type scope :: :joins | :own | :none | nil

  @doc """
  What the code that intercepts a call does with the transaction, by its links, each with
  the element of that code.

      iex> code = SdmapSdk.Element.new("function", "a", "aspect", attributes: %{"aspect" => %{"concerns" => ["transaction"]}})
      iex> link = &SdmapSdk.Link.new("intercepts", code.id, "b", &1)
      iex> own = %{"transaction" => %{"propagation" => "requires_new"}}
      iex> SdmapReach.Transaction.scope([{link.(own), code}])
      :own
      iex> SdmapReach.Transaction.scope([{link.(%{}), code}])
      :joins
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

  @doc "Whether a call with this scope begins a transaction, by whether its caller is in one."
  @spec opens?(scope(), boolean()) :: boolean()
  def opens?(scope, in_one?), do: scope == :own or (scope == :joins and not in_one?)

  @doc """
  Whether a listener runs before the end of the sender's transaction, or behind it; `nil` if
  it does not wait for that.
  """
  @spec end_of(Link.t()) :: :before | :behind | nil
  def end_of(%Link{type: "listens", attributes: %{"phase" => "before_commit"}}), do: :before
  def end_of(%Link{type: "listens", attributes: %{"phase" => _}}), do: :behind
  def end_of(_link), do: nil

  @doc """
  Whether the order is open in which these listeners of an event run: two run at the same
  moment, and no `precedence` says which one first. Those in threads of their own run beside each
  other anyway.

      iex> listens = &SdmapSdk.Link.new("listens", &1, "event", &2)
      iex> at_once = %{"synchronous" => true}
      iex> SdmapReach.Transaction.any_order?([listens.("a", at_once), listens.("b", at_once)])
      true
      iex> late = %{"phase" => "after_commit"}
      iex> SdmapReach.Transaction.any_order?([listens.("a", at_once), listens.("b", late)])
      false
      iex> first = &Map.put(at_once, "precedence", &1)
      iex> SdmapReach.Transaction.any_order?([listens.("a", first.(1)), listens.("b", first.(2))])
      false
  """
  @spec any_order?([Link.t()]) :: boolean()
  def any_order?(listens) do
    for(%Link{attributes: a} = l <- listens, in_turn?(l), do: {a["phase"], a["precedence"]})
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
    |> Enum.any?(fn {_phase, given} ->
      match?([_, _ | _], given) and (nil in given or given != Enum.uniq(given))
    end)
  end

  @doc """
  Whether these listeners run one after another in an order that is known: none has a thread
  of its own, and the order is not open (`any_order?/1`).
  """
  @spec in_turn?([Link.t()] | Link.t()) :: boolean()
  def in_turn?(listens) when is_list(listens),
    do: Enum.all?(listens, &in_turn?/1) and not any_order?(listens)

  def in_turn?(%Link{type: type, attributes: a} = l) do
    type == "listens" and
      (Concurrent.at_once?(l) or (a["phase"] != nil and a["synchronous"] != false))
  end

  @doc """
  What waits for the end of a transaction, `{end_of, step}`, in the order in which it runs.

      iex> SdmapReach.Transaction.in_order(behind: 1, before: 2, behind: 3)
      [2, 1, 3]
  """
  @spec in_order([{:before | :behind, step}]) :: [step] when step: term()
  def in_order(waiting) do
    {before, behind} = Enum.split_with(waiting, &(elem(&1, 0) == :before))
    Enum.map(before ++ behind, &elem(&1, 1))
  end
end

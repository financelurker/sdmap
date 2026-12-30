# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJavaArchive.Publishers do
  @moduledoc """
  Which functions that a method gives to a `Mono` or `Flux` surely run.

  A publisher runs nothing when the method makes it, only once something
  subscribes to it: `Mono.fromRunnable(λ)` alone does nothing. So `λ` surely
  runs only if the same method starts the chain it is in:

    * `block()` waits for the chain, so a method that returns normally has
      `:completed` it.
    * `subscribe()` only has it `:started`: an error may end the chain
      without the method knowing it. The same holds for what comes before an
      operator that handles an error (`onErrorResume`) or stops early (`take`).

  What makes a publisher runs its function when the chain is started, `then`
  goes on once it completed, and an operator for the elements (`map`,
  `doOnNext`) needs an element that the method shows: `Mono.just(order)`. All
  else, such as what comes after a `filter`, `onErrorResume` or a chain that the method returns,
  may run or not.
  """

  @prefix ~r/^reactor\.core\.publisher\.(Mono|Flux)#(\w+)\(/

  # What runs its function whenever something subscribes to it.
  @at_start ~w(defer deferContextual doFinally doFirst doOnSubscribe fromCallable fromRunnable
               fromSupplier)
  # What runs its function for each element.
  @for_each ~w(concatMap doOnNext filter flatMap flatMapMany flatMapSequential map)
  # What a `Mono` does when it completes; a `Flux` may be cancelled before.
  @at_end ~w(doOnSuccess doOnTerminate)
  # What lets the chain complete although what comes before did not: it handles
  # an error or needs no more elements.
  @cuts ~w(all any elementAt hasElement hasElements next onErrorComplete onErrorContinue
           onErrorResume onErrorReturn take takeUntil takeUntilOther takeWhile timeout)
  # What completes only once each publisher that it gets did. `zip` is none: it
  # leaves out the others if one is empty.
  @joins ~w(and concat concatWith merge mergeWith then thenEmpty thenMany when)
  # What gives an element for each that it gets.
  @passes ~w(cache doFinally doFirst doOnEach doOnNext doOnSubscribe doOnSuccess doOnTerminate log
             map publishOn subscribeOn)
  # What gives an element in any case.
  @gives ~w(collectList count defaultIfEmpty thenReturn)

  @typedoc "How far a publisher surely gets, or `nil`."
  @type state :: :completed | :started | nil

  @doc "Whether the method, by its key, is one of a `Mono` or `Flux`."
  @spec publisher?(String.t()) :: boolean()
  def publisher?(key), do: key =~ @prefix

  @doc """
  How far a publisher gets by one use: the call `key` made on it (`:on`) or
  that gets it as an argument, which itself gets as far as `state`, on a
  publisher that is surely `empty?`.
  """
  @spec state(String.t(), :on | :argument, state(), boolean()) :: state()
  def state(key, at, state, empty?) do
    case name(key) do
      nil -> nil
      name when at == :on -> below(name, state)
      "switchIfEmpty" when empty? -> completed(state)
      name when name in @joins -> completed(state)
      _ -> nil
    end
  end

  # How far a publisher gets by what the method calls on it.
  defp below(name, _state) when name in ~w(block blockLast), do: :completed
  defp below(name, _state) when name in ~w(blockFirst subscribe), do: :started
  defp below(name, state) when name in @cuts, do: state && :started
  defp below(_name, state), do: state

  defp completed(state), do: if(state == :completed, do: state)

  @doc """
  Whether the call `key` runs the function that it gets, if its result gets
  as far as `state`; `filled?`: whether the publisher that it is made on
  surely has an element.
  """
  @spec runs?(String.t(), state(), boolean()) :: boolean()
  def runs?(key, state, filled?) do
    name = name(key)

    (state != nil and name in @at_start) or
      (state == :completed and
         ((name in @for_each and filled?) or (name in @at_end and key =~ "Mono#")))
  end

  @doc """
  Whether the result of a call surely has an element; `filled?`: whether
  the publisher that it is made on has one.
  """
  @spec filled?(map(), boolean()) :: boolean()
  def filled?(%{"method" => key} = node, filled?) do
    case {name(key), node["from"]} do
      {"just", [%{"computed" => []}]} -> false
      {"just", [%{"computed" => _}]} -> true
      {"just", [_]} -> not (key =~ "#just([")
      {"range", [_, %{"constant" => count}]} -> count != "0"
      {name, _} -> name in @gives or (name in @passes and filled?)
    end
  end

  @doc "Whether the call `key` gives an element for each that it gets."
  @spec passes?(String.t()) :: boolean()
  def passes?(key), do: name(key) in @passes

  @doc "Whether the call gives a publisher without any element."
  @spec empty?(map() | nil) :: boolean()
  def empty?(%{"method" => key}), do: name(key) in ~w(empty fromRunnable)
  def empty?(_node), do: false

  defp name(key) do
    case Regex.run(@prefix, key) do
      [_, _type, name] -> name
      nil -> nil
    end
  end
end

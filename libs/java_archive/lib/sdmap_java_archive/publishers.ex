# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJavaArchive.Publishers do
  @moduledoc """
  How far the methods of a `Mono` or `Flux` fetch what comes before them, and which
  functions they run then (see `SdmapJavaArchive.Fetched`).

  A publisher runs nothing when the method makes it, only once something
  subscribes to it: `Mono.fromRunnable(λ)` alone does nothing.

    * `block()` waits for the chain, so a method that returns normally has
      fetched `:all` of it.
    * `subscribe()` only has it started (`:first`): an error may end the chain
      without the method knowing it. The same holds for what comes before an
      operator that handles an error (`onErrorResume`) or stops early (`take`).

  What makes a publisher runs its function when the chain is started, `then`
  goes on once it completed, and an operator for the elements (`map`,
  `doOnNext`) needs an element that the method shows: `Mono.just(order)`.
  Behind a step that may fail (`safe?/2`), only what is fetched whole surely runs.
  """

  alias SdmapJavaArchive.{Fetched, Held}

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
  # What subscribes to the publisher that its function returns.
  @subscribes ~w(concatMap defer flatMap flatMapMany flatMapSequential onErrorResume)
  # What gives a publisher that does not fail, or does not make one fail.
  @safe ~w(empty just range)
  @still ~w(cache log)

  @doc "Whether the method, by its key, is one of a `Mono` or `Flux`."
  @spec publisher?(String.t()) :: boolean()
  def publisher?(key), do: key =~ @prefix

  @doc """
  How far the call `key` fetches the publisher that it is made on, if its result is
  fetched as far as `fetched`.
  """
  @spec below(String.t(), Fetched.fetched()) :: Fetched.fetched()
  def below(key, fetched) do
    case name(key) do
      name when name in ~w(block blockLast blockOptional) -> :all
      name when name in ~w(blockFirst subscribe) -> :first
      name when name in @cuts -> if fetched == :all, do: :first, else: fetched
      _ -> fetched
    end
  end

  @doc """
  How far the call `key` fetches a publisher that it gets as an argument, if its result
  is fetched as far as `fetched` and what it is made on holds `held`; `safe?`: whether
  that surely does not fail.
  """
  @spec beside(String.t(), Fetched.fetched(), Held.held(), boolean()) :: Fetched.fetched()
  def beside(_key, :none, _held, _safe?), do: :none

  def beside(key, fetched, held, safe?) do
    case name(key) do
      "switchIfEmpty" -> instead(held, fetched, safe?)
      "from" -> fetched
      name when name in @joins and (fetched == :all or safe?) -> fetched
      _ -> nil
    end
  end

  defp instead(:none, fetched, safe?), do: if(fetched == :all or safe?, do: fetched)
  defp instead(held, _fetched, _safe?), do: if(Held.filled?(held), do: :none)

  @doc """
  Whether the call `key` runs the function that is its argument `n`, if its result is
  fetched as far as `fetched`, and what it is made on holds `held` (`safe?`: without
  that it may fail).
  """
  @spec runs(String.t(), non_neg_integer(), Fetched.fetched(), {Held.held(), boolean()}) ::
          Fetched.runs()
  def runs(key, n, fetched, {held, safe?}) do
    case {name(key), fetched} do
      {"subscribe", _} -> if(n == 0, do: each(held, safe?), else: :possible)
      {_, :none} -> :never
      {name, _} when name in @at_start -> if(fetched == nil, do: :possible, else: :sure)
      {name, _} -> once_started(name, key, held, fetched == :all or (fetched == :first and safe?))
    end
  end

  defp once_started(name, _key, held, surely?) when name in @for_each, do: each(held, surely?)

  defp once_started(name, key, _held, true) when name in @at_end,
    do: if(key =~ "Mono#", do: :sure, else: :possible)

  defp once_started(_name, _key, _held, _surely?), do: :possible

  defp each(:none, _surely?), do: :never
  defp each(held, surely?), do: if(surely? and Held.filled?(held), do: :sure, else: :possible)

  @doc """
  How far the call `key` fetches what the function that it gets returns, each time that
  this runs, if its result is fetched as far as `fetched`.
  """
  @spec inside(String.t(), Fetched.fetched()) :: Fetched.fetched()
  def inside(key, fetched), do: if(name(key) in @subscribes, do: fetched)

  @doc """
  Whether what a call gives surely does not fail; `safe?`: whether what it is made on
  does not.
  """
  @spec safe?(String.t(), boolean()) :: boolean()
  def safe?(key, safe?), do: name(key) in @safe or (safe? and name(key) in @still)

  @doc "Whether the call `key` gives an element for each that it gets."
  @spec passes?(String.t()) :: boolean()
  def passes?(key), do: name(key) in @passes

  defp name(key) do
    case Regex.run(@prefix, key) do
      [_, _type, name] -> name
      nil -> nil
    end
  end
end

# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapReactor.Operators do
  @moduledoc """
  What the methods of Reactor's `Mono` and `Flux` do in a chain (see
  `SdmapJavaArchive.Chains`). An operator that is not listed stays one, but
  the map does not say what it does.
  """

  @behaviour SdmapJavaArchive.Chains

  alias SdmapJavaArchive.Chains.Collectors

  @mono "reactor.core.publisher.Mono"
  @flux "reactor.core.publisher.Flux"
  @publishers [@mono, @flux]

  # The static methods, which make a `Mono` or `Flux`.
  @starts ~w(just justOrEmpty from fromArray fromCallable fromCompletionStage fromDirect fromFuture fromIterable fromRunnable fromStream fromSupplier defer deferContextual create push generate range interval delay using usingWhen zip zipDelayError concat concatDelayError merge mergeSequential combineLatest first firstWithSignal firstWithValue when whenDelayError switchOnNext)
  @no_operators ~w(error empty never)

  @operators %{
    "filter" => {"keep_if", :keeps},
    "map" => {"transform", :maps},
    "concatMap" => {"call_and_wait_in_order", :inner},
    "flatMapMany" => {"call_and_wait_for_many", :inner},
    "distinct" => {"drop_duplicates", :keeps},
    "take" => {"take_first", :keeps},
    "skip" => {"skip_first", :keeps},
    "sort" => {"sort", :keeps},
    "defaultIfEmpty" => {"if_none", :keeps},
    "onErrorResume" => {"on_error_instead", :keeps},
    "onErrorReturn" => {"on_error_return", :keeps},
    "onErrorMap" => {"on_error_turn_into", :keeps},
    "doOnNext" => {"also_each", :keeps},
    "doOnError" => {"also_on_error", :keeps},
    "doOnSuccess" => {"also_when_done", :keeps},
    "buffer" => {"batch", {:wraps, "java.util.List<", ">"}},
    "count" => {"count", {:gives, "long"}},
    "reduce" => {"combine", :unknown},
    "zipWith" => {"combine", :unknown},
    "then" => {"when_done", :ends},
    "thenReturn" => {"when_done_return", :unknown},
    "timeout" => {"give_up_after", :keeps},
    "retry" => {"retry", :keeps},
    "subscribe" => {"start", :ends},
    "block" => {"start_and_wait", :unknown}
  }

  @doc "Whether a method, by its key, is one of `Mono` or `Flux`."
  @spec call?(String.t() | nil) :: boolean()
  def call?(@mono <> "#" <> _), do: true
  def call?(@flux <> "#" <> _), do: true
  def call?(_key), do: false

  @impl true
  def role(class, name, _descriptor) when class in @publishers do
    cond do
      name in @starts -> :start
      name in @no_operators -> nil
      true -> :operator
    end
  end

  def role(_class, _name, _descriptor), do: nil

  @impl true
  def elements(@mono), do: {"optional", true}
  def elements(@flux), do: {"many", true}
  def elements(_class), do: nil

  @impl true
  def operator(@flux, "collect", %{calls: calls}), do: Collectors.collect(calls)

  def operator(class, name, given) do
    {does, typing} = operator(class, name)

    fails =
      Enum.any?(given.calls, fn {class, name} -> class in @publishers and name == "error" end)

    more =
      for {key, value} <- [{"does", does}, {"fails", fails} | constant(name, given)],
          value not in [nil, false],
          into: %{},
          do: {key, value}

    {more, typing}
  end

  defp operator(@mono, "flatMap"), do: {"call_and_wait", :inner}
  defp operator(@flux, "flatMap"), do: {"call_and_wait_at_once", :inner}
  defp operator(@mono, "switchIfEmpty"), do: {"if_none_instead", {:keeps, "one"}}
  defp operator(@flux, "switchIfEmpty"), do: {"if_none_instead", :keeps}

  defp operator(_class, "collectList"), do: {"collect_list", Collectors.typing("collect_list")}

  defp operator(_class, name), do: Map.get(@operators, name, {nil, :unknown})

  # The constant that says how many, or on which error.
  defp constant(name, given) when name in ["flatMap", "buffer", "take", "skip"],
    do: [{"limit", given.number}]

  defp constant(name, given) when name in ["onErrorResume", "onErrorReturn", "onErrorMap"],
    do: [{"error", given.class}]

  defp constant(_name, _given), do: []
end

# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJavaArchive.Streams do
  @moduledoc """
  How far the methods of a stream of the JDK fetch what comes before them (see
  `SdmapJavaArchive.Fetched`).

  An operator, such as `map`, runs nothing until another call reads the stream:
  `toList()` reads `:all` of it, `findFirst()` up to the first element that gets there.
  `count()` may leave out the steps before it.
  """

  alias SdmapJavaArchive.{Fetched, Held}

  @prefix ~r/^java\.util\.stream\.(\w*Stream)#(\w+)\(/
  @all ~w(average collect forEach forEachOrdered max min reduce sum summaryStatistics toArray
          toList)
  @first ~w(allMatch anyMatch findAny findFirst noneMatch)
  @doc "Whether the method, by its key, is one of a stream."
  @spec stream?(String.t()) :: boolean()
  def stream?(key), do: key =~ @prefix

  @doc "Whether the method, by its key, gives a stream."
  @spec operator?(String.t()) :: boolean()
  def operator?(key), do: stream?(key) and key =~ ~r/\)Ljava\/util\/stream\/\w*Stream;$/

  @doc """
  How far the call `key` fetches the stream that it is made on, if its result, which
  holds `held`, is fetched as far as `fetched`.
  """
  @spec below(String.t(), Fetched.fetched(), Held.held()) :: Fetched.fetched()
  def below(key, fetched, held) do
    case name(key) do
      name when name in @all -> :all
      name when name in @first -> :first
      "limit" -> limited(fetched, Held.filled?(held))
      "takeWhile" -> up_to(fetched)
      "sorted" when fetched == :first -> :all
      _ -> if operator?(key), do: fetched
    end
  end

  # `limit(0)` reads nothing.
  defp limited(fetched, filled?) when filled? or fetched == :none, do: up_to(fetched)
  defp limited(_fetched, _filled?), do: nil

  defp up_to(:all), do: :first
  defp up_to(fetched), do: fetched

  @doc "How far the call `key` fetches a stream that it gets as an argument."
  @spec beside(String.t(), Fetched.fetched()) :: Fetched.fetched()
  def beside(key, fetched),
    do: if(fetched == :none or (fetched == :all and name(key) == "concat"), do: fetched)

  @doc "How far the call `key` fetches what the function that it gets returns."
  @spec inside(String.t(), Fetched.fetched()) :: Fetched.fetched()
  def inside(key, fetched), do: if(name(key) =~ ~r/^flatMap/, do: fetched)

  @doc "Whether the call `key` surely reads the stream for the function that it gets."
  @spec reads?(String.t(), Fetched.fetched()) :: boolean()
  def reads?(key, fetched),
    do: if(operator?(key), do: fetched in [:first, :all], else: name(key) in (@all ++ @first))

  defp name(key) do
    [_, _type, name] = Regex.run(@prefix, key)
    name
  end
end

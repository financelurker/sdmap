# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJar.Containers do
  @moduledoc """
  What the generic types of the JDK hold, for the attribute `containers`
  of an artifact (see `SdmapJavaArchive.Containers`).
  """

  @many ~w(java.util.List java.util.ArrayList java.util.LinkedList java.util.Set
           java.util.HashSet java.util.LinkedHashSet java.util.TreeSet java.util.SortedSet
           java.util.NavigableSet java.util.Collection java.util.Queue java.util.Deque
           java.lang.Iterable java.util.Iterator java.util.stream.Stream)
  # A map holds its values, the second type argument.
  @maps ~w(java.util.Map java.util.HashMap java.util.LinkedHashMap java.util.TreeMap
           java.util.SortedMap java.util.NavigableMap java.util.concurrent.ConcurrentMap
           java.util.concurrent.ConcurrentHashMap)
  @one ~w(java.util.concurrent.CompletableFuture java.util.concurrent.CompletionStage
          java.util.concurrent.Future)

  @table Map.new(
           Enum.map(@many, &{&1, %{"holds" => "many"}}) ++
             Enum.map(@maps, &{&1, %{"holds" => "many", "argument" => 1}}) ++
             Enum.map(@one, &{&1, %{"holds" => "one"}}) ++
             [{"java.util.Optional", %{"holds" => "optional"}}]
         )

  @doc "What each type holds, by its name."
  @spec table() :: SdmapJavaArchive.Containers.table()
  def table, do: @table
end

# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJavaArchive.Jdk do
  @moduledoc """
  The super types of common types of the JDK, whose code no artifact
  holds, as of Java 21. The exceptions are those of
  `SdmapJavaArchive.Exceptions`.
  """

  alias SdmapJavaArchive.Exceptions

  # Each type with its kind, its super class, if other than Object, and its
  # interfaces.
  @table """
  java.io.Closeable interface java.lang.AutoCloseable
  java.io.File class java.io.Serializable java.lang.Comparable
  java.io.Flushable interface
  java.io.InputStream class java.io.Closeable
  java.io.OutputStream class java.io.Closeable java.io.Flushable
  java.io.Reader class java.lang.Readable java.io.Closeable
  java.io.Serializable interface
  java.io.Writer class java.lang.Appendable java.io.Closeable java.io.Flushable
  java.lang.AbstractStringBuilder class java.lang.Appendable java.lang.CharSequence
  java.lang.Appendable interface
  java.lang.AutoCloseable interface
  java.lang.Boolean final java.io.Serializable java.lang.Comparable java.lang.constant.Constable
  java.lang.Byte final java.lang.Number java.lang.Comparable java.lang.constant.Constable
  java.lang.CharSequence interface
  java.lang.Character final java.io.Serializable java.lang.Comparable java.lang.constant.Constable
  java.lang.Cloneable interface
  java.lang.Comparable interface
  java.lang.Double final java.lang.Number java.lang.Comparable java.lang.constant.Constable java.lang.constant.ConstantDesc
  java.lang.Enum class java.lang.constant.Constable java.lang.Comparable java.io.Serializable
  java.lang.Float final java.lang.Number java.lang.Comparable java.lang.constant.Constable java.lang.constant.ConstantDesc
  java.lang.Integer final java.lang.Number java.lang.Comparable java.lang.constant.Constable java.lang.constant.ConstantDesc
  java.lang.Iterable interface
  java.lang.Long final java.lang.Number java.lang.Comparable java.lang.constant.Constable java.lang.constant.ConstantDesc
  java.lang.Number class java.io.Serializable
  java.lang.Object class
  java.lang.Readable interface
  java.lang.Record class
  java.lang.Runnable interface
  java.lang.Short final java.lang.Number java.lang.Comparable java.lang.constant.Constable
  java.lang.String final java.io.Serializable java.lang.Comparable java.lang.CharSequence java.lang.constant.Constable java.lang.constant.ConstantDesc
  java.lang.StringBuilder final java.lang.AbstractStringBuilder java.lang.Appendable java.io.Serializable java.lang.Comparable java.lang.CharSequence
  java.lang.Throwable class java.io.Serializable
  java.lang.Void final
  java.lang.constant.Constable interface
  java.lang.constant.ConstantDesc interface
  java.math.BigDecimal class java.lang.Number java.lang.Comparable
  java.math.BigInteger class java.lang.Number java.lang.Comparable
  java.net.URI final java.lang.Comparable java.io.Serializable
  java.net.URL final java.io.Serializable
  java.nio.file.Path interface java.lang.Comparable java.lang.Iterable java.nio.file.Watchable
  java.nio.file.Watchable interface
  java.time.Duration final java.time.temporal.TemporalAmount java.lang.Comparable java.io.Serializable
  java.time.Instant final java.time.temporal.Temporal java.time.temporal.TemporalAdjuster java.lang.Comparable java.io.Serializable
  java.time.LocalDate final java.time.temporal.Temporal java.time.temporal.TemporalAdjuster java.time.chrono.ChronoLocalDate java.io.Serializable
  java.time.LocalDateTime final java.time.temporal.Temporal java.time.temporal.TemporalAdjuster java.time.chrono.ChronoLocalDateTime java.io.Serializable
  java.time.LocalTime final java.time.temporal.Temporal java.time.temporal.TemporalAdjuster java.lang.Comparable java.io.Serializable
  java.time.OffsetDateTime final java.time.temporal.Temporal java.time.temporal.TemporalAdjuster java.lang.Comparable java.io.Serializable
  java.time.Period final java.time.chrono.ChronoPeriod java.io.Serializable
  java.time.ZoneId class java.io.Serializable
  java.time.ZonedDateTime final java.time.temporal.Temporal java.time.chrono.ChronoZonedDateTime java.io.Serializable
  java.time.chrono.ChronoLocalDate interface java.time.temporal.Temporal java.time.temporal.TemporalAdjuster java.lang.Comparable
  java.time.chrono.ChronoLocalDateTime interface java.time.temporal.Temporal java.time.temporal.TemporalAdjuster java.lang.Comparable
  java.time.chrono.ChronoPeriod interface java.time.temporal.TemporalAmount
  java.time.chrono.ChronoZonedDateTime interface java.time.temporal.Temporal java.lang.Comparable
  java.time.temporal.Temporal interface java.time.temporal.TemporalAccessor
  java.time.temporal.TemporalAccessor interface
  java.time.temporal.TemporalAdjuster interface
  java.time.temporal.TemporalAmount interface
  java.util.AbstractCollection class java.util.Collection
  java.util.AbstractList class java.util.AbstractCollection java.util.List
  java.util.AbstractMap class java.util.Map
  java.util.AbstractSequentialList class java.util.AbstractList
  java.util.AbstractSet class java.util.AbstractCollection java.util.Set
  java.util.ArrayDeque class java.util.AbstractCollection java.util.Deque java.lang.Cloneable java.io.Serializable
  java.util.ArrayList class java.util.AbstractList java.util.List java.util.RandomAccess java.lang.Cloneable java.io.Serializable
  java.util.Collection interface java.lang.Iterable
  java.util.Date class java.io.Serializable java.lang.Cloneable java.lang.Comparable
  java.util.Deque interface java.util.Queue java.util.SequencedCollection
  java.util.Dictionary class
  java.util.EnumMap class java.util.AbstractMap java.io.Serializable java.lang.Cloneable
  java.util.EnumSet class java.util.AbstractSet java.lang.Cloneable java.io.Serializable
  java.util.HashMap class java.util.AbstractMap java.util.Map java.lang.Cloneable java.io.Serializable
  java.util.HashSet class java.util.AbstractSet java.util.Set java.lang.Cloneable java.io.Serializable
  java.util.Hashtable class java.util.Dictionary java.util.Map java.lang.Cloneable java.io.Serializable
  java.util.Iterator interface
  java.util.LinkedHashMap class java.util.HashMap java.util.SequencedMap
  java.util.LinkedHashSet class java.util.HashSet java.util.SequencedSet java.lang.Cloneable java.io.Serializable
  java.util.LinkedList class java.util.AbstractSequentialList java.util.List java.util.Deque java.lang.Cloneable java.io.Serializable
  java.util.List interface java.util.SequencedCollection
  java.util.Locale final java.lang.Cloneable java.io.Serializable
  java.util.Map interface
  java.util.NavigableMap interface java.util.SortedMap
  java.util.NavigableSet interface java.util.SortedSet
  java.util.Optional final
  java.util.Properties class java.util.Hashtable
  java.util.Queue interface java.util.Collection
  java.util.RandomAccess interface
  java.util.SequencedCollection interface java.util.Collection
  java.util.SequencedMap interface java.util.Map
  java.util.SequencedSet interface java.util.SequencedCollection java.util.Set
  java.util.Set interface java.util.Collection
  java.util.SortedMap interface java.util.SequencedMap
  java.util.SortedSet interface java.util.Set java.util.SequencedSet
  java.util.TreeMap class java.util.AbstractMap java.util.NavigableMap java.lang.Cloneable java.io.Serializable
  java.util.TreeSet class java.util.AbstractSet java.util.NavigableSet java.lang.Cloneable java.io.Serializable
  java.util.UUID final java.io.Serializable java.lang.Comparable
  java.util.concurrent.Callable interface
  java.util.concurrent.CompletableFuture class java.util.concurrent.Future java.util.concurrent.CompletionStage
  java.util.concurrent.CompletionStage interface
  java.util.concurrent.ConcurrentHashMap class java.util.AbstractMap java.util.concurrent.ConcurrentMap java.io.Serializable
  java.util.concurrent.ConcurrentMap interface java.util.Map
  java.util.concurrent.Future interface
  java.util.function.BiFunction interface
  java.util.function.Consumer interface
  java.util.function.Function interface
  java.util.function.Predicate interface
  java.util.function.Supplier interface
  java.util.stream.BaseStream interface java.lang.AutoCloseable
  java.util.stream.Stream interface java.util.stream.BaseStream
  """

  @types for line <- String.split(@table, "\n", trim: true),
             [name, kind | supers] = String.split(line),
             into: %{},
             do: {name, {kind, supers}}

  @methods %{
    "java.io.Serializable" => [],
    "java.lang.Cloneable" => [],
    "java.lang.Object" => [
      {"clone", []},
      {"equals", ["java.lang.Object"]},
      {"finalize", []},
      {"hashCode", []},
      {"toString", []}
    ]
  }

  @typedoc """
  A type: the names of its super types, itself included, sorted; whether it
  is final or an interface; and the methods that code may override, `nil`
  for most types.
  """
  @type type :: %{
          supertypes: [String.t()],
          final: boolean(),
          interface: boolean(),
          methods: [{String.t(), [String.t()]}] | nil
        }

  @doc """
  What is known about a type of the JDK, or `nil`.

      iex> SdmapJavaArchive.Jdk.type("java.lang.Integer").supertypes
      ["java.io.Serializable", "java.lang.Comparable", "java.lang.Integer", "java.lang.Number",
       "java.lang.Object", "java.lang.constant.Constable", "java.lang.constant.ConstantDesc"]
      iex> SdmapJavaArchive.Jdk.type("a.B")
      nil
  """
  @spec type(String.t()) :: type() | nil
  def type(name) do
    with {kind, _} <- known(name) do
      %{
        supertypes: ["java.lang.Object" | above(name)] |> Enum.uniq() |> Enum.sort(),
        final: kind == "final",
        interface: kind == "interface",
        methods: @methods[name]
      }
    end
  end

  defp known(name) do
    case {@types[name], Exceptions.super(name)} do
      {nil, nil} -> nil
      {nil, super} -> {"class", [super]}
      {known, _} -> known
    end
  end

  defp above(name) do
    {_kind, supers} = known(name)
    [name | Enum.flat_map(supers, &above/1)]
  end
end

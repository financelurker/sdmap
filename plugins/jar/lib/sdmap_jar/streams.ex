# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJar.Streams do
  @moduledoc """
  The chains that belong to Java itself (see `SdmapJavaArchive.Chains`):
  the operators of `java.util.stream`, `forEach` and `removeIf` of the
  JDK's collections, each a chain of one operator, and what `java.util.Optional`
  does if it has an element, or none.
  """

  @behaviour SdmapJavaArchive.Chains

  alias SdmapJavaArchive.Chains.Collectors

  @streams ~w(java.util.stream.Stream java.util.stream.IntStream java.util.stream.LongStream java.util.stream.DoubleStream)
  @starts ~w(of ofNullable concat iterate generate range rangeClosed)
  @no_operators ~w(empty builder)

  @collections ~w(java.lang.Iterable java.util.Collection java.util.List java.util.ArrayList java.util.LinkedList java.util.Set java.util.HashSet java.util.TreeSet java.util.LinkedHashSet java.util.Map java.util.HashMap java.util.TreeMap java.util.LinkedHashMap)

  @optional "java.util.Optional"
  @optional_operators ~w(filter map flatMap ifPresent ifPresentOrElse or orElseGet)

  @operators %{
    "filter" => {"keep_if", :keeps},
    "map" => {"transform", :maps},
    "mapToObj" => {"transform", :maps},
    "mapToInt" => {"transform", :unknown},
    "mapToLong" => {"transform", :unknown},
    "mapToDouble" => {"transform", :unknown},
    "flatMap" => {"expand", :inner},
    "distinct" => {"drop_duplicates", :keeps},
    "limit" => {"take_first", :keeps},
    "skip" => {"skip_first", :keeps},
    "peek" => {"also_each", :keeps},
    "forEach" => {"for_each", :ends},
    "ifPresent" => {"for_each", :ends},
    "or" => {"if_none_instead", :keeps},
    "orElseGet" => {"if_none", :keeps},
    "removeIf" => {"remove_if", {:gives, "boolean"}},
    "count" => {"count", {:gives, "long"}},
    "anyMatch" => {"check_any", {:gives, "boolean"}},
    "allMatch" => {"check_all", {:gives, "boolean"}},
    "noneMatch" => {"check_none", {:gives, "boolean"}},
    "reduce" => {"combine", :unknown}
  }

  @one_of_them %{
    "findFirst" => "take_first",
    "findAny" => "take_any",
    "min" => "take_smallest",
    "max" => "take_largest"
  }

  @impl true
  def role(class, name, _descriptor) when class in @streams do
    cond do
      name in @starts -> :start
      name in @no_operators -> nil
      true -> :operator
    end
  end

  def role(_class, name, descriptor) when name in ["stream", "parallelStream"],
    do: if(String.ends_with?(descriptor, ")Ljava/util/stream/Stream;"), do: :start)

  def role(class, name, descriptor)
      when name in ["forEach", "removeIf"] and class in @collections,
      do: if(String.contains?(descriptor, "function/"), do: :operator)

  def role(@optional, name, _descriptor) when name in @optional_operators, do: :operator
  def role(@optional, "orElseThrow", "(Ljava" <> _), do: :operator
  def role(@optional, name, _descriptor) when name in ["of", "ofNullable"], do: :start
  def role(_class, _name, _descriptor), do: nil

  @impl true
  def elements(class) when class in @streams or class in @collections, do: {"many", false}
  def elements(@optional), do: {"optional", false}
  def elements(_class), do: nil

  @impl true
  def operator(_class, "collect", %{calls: calls}), do: Collectors.collect(calls)

  def operator(_class, "toList", _given),
    do: {%{"does" => "collect_list"}, Collectors.typing("collect_list")}

  def operator(_class, "sorted", %{parameters: count}),
    do: {%{"does" => if(count == 0, do: "sort", else: "sort_by")}, :keeps}

  def operator(_class, "ifPresentOrElse", _given),
    do: [{%{"does" => "for_each"}, {:keeps, "optional"}}, {%{"does" => "if_none"}, :ends}]

  def operator(_class, "orElseThrow", _given),
    do: {%{"does" => "if_none_instead", "fails" => true}, :keeps}

  def operator(_class, name, _given) when is_map_key(@one_of_them, name),
    do: {%{"does" => @one_of_them[name]}, :keeps}

  def operator(_class, name, %{number: number}) do
    case @operators[name] do
      nil ->
        {%{}, :unknown}

      {does, typing} when name in ["limit", "skip"] and number != nil ->
        {%{"does" => does, "limit" => number}, typing}

      {does, typing} ->
        {%{"does" => does}, typing}
    end
  end
end

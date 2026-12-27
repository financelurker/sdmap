# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapSpring.Recovery do
  @moduledoc """
  The `@Recover` methods that Spring Retry may call when the last attempt
  of a `@Retryable` or `@CircuitBreaker` method has failed.

  As Spring's `RecoverAnnotationRecoveryHandler` does, they are looked for
  in the class of the method and its super classes, by

    * their name, if the annotation says one (`recover`);
    * their return type: that of the method, or if none has just this one,
      a type below it;
    * their parameters: the exception, if they take one, and then the first
      parameters of the method.

  Which exception a method throws is not known, but one that the compiler
  checks can only come from a method that declares it: a `@Recover` method
  for such an exception that the method does not declare never runs. This
  is so in Java; Kotlin checks none.
  """

  alias SdmapJavaArchive.ClassFile
  alias SdmapJavaFlow.Types
  alias SdmapSdk.Element
  alias SdmapSpring.Java

  @recover "org.springframework.retry.annotation.Recover"
  @throwable "java.lang.Throwable"
  @unchecked ["java.lang.RuntimeException", "java.lang.Error"]
  @primitive ~w(boolean byte char double float int long short void)

  @typedoc "The `@Recover` methods of a class and its super classes, by its key."
  @type index :: %{String.t() => [Element.t()]}

  @doc "Reads the `@Recover` methods of all types; a type without any is left out."
  @spec index(Java.t()) :: index()
  def index(java) do
    own =
      for {key, type} <- java.types,
          methods = Enum.filter(Java.methods(java, type), &recover?(java, &1)),
          methods != [],
          into: %{},
          do: {key, methods}

    for {key, type} <- java.types,
        own != %{},
        methods = Enum.flat_map(Java.super_classes(java, type), &(own[&1.key] || [])),
        methods != [],
        into: %{},
        do: {key, Enum.uniq(methods)}
  end

  defp recover?(java, method), do: Java.find(java, Java.annotations(method), @recover) != []

  @doc """
  The exceptions that the methods of each class with `@Recover` methods
  declare, by its key and their signature. `read` gives the bytes of a class.
  """
  @spec thrown(Java.t(), (Element.t() -> {:ok, binary()} | term())) :: thrown()
  def thrown(java, read) do
    for {key, _methods} <- java.recoveries, {:ok, bytes} <- [read.(java.types[key])], into: %{} do
      {key, ClassFile.throws(bytes)}
    end
  end

  @typedoc "What `thrown/2` gives."
  @type thrown :: %{String.t() => %{String.t() => [String.t()]}}

  @doc """
  Those that may run after a failure of `method`, by their key; with
  `name`, only those with this name. `thrown` is that of `thrown/2`.
  """
  @spec of(
          Java.t(),
          Types.t(),
          thrown(),
          Element.t(),
          String.t() | nil
        ) ::
          [Element.t()]
  def of(java, types, thrown, method, name) do
    returns = method.attributes["returns"]
    class = Java.owner(java, method)

    fitting =
      for m <- java.recoveries[class.key] || [],
          name == nil or Java.method_name(m) == name,
          related?(types, m.attributes["returns"], returns),
          {exception, parameters} = taken(types, m, method),
          takes?(types, parameters, method.attributes["parameters"] || []),
          exception == nil or thrown?(java, types, thrown, class, method, exception),
          do: m

    exact = Enum.filter(fitting, &(&1.attributes["returns"] == returns))
    Enum.sort_by(if(exact == [], do: fitting, else: exact), & &1.key)
  end

  # The exception that a `@Recover` method takes, if it takes one, and its
  # other parameters. A type that is not known is taken for one, unless the
  # method has it as its first parameter, too.
  defp taken(types, recover, method) do
    given = List.first(method.attributes["parameters"] || [])

    case recover.attributes["parameters"] || [] do
      [first | rest] when first not in @primitive and first != given ->
        if @throwable in supertypes(types, first) or not complete?(types, first),
          do: {first, rest},
          else: {nil, [first | rest]}

      all ->
        {nil, all}
    end
  end

  defp takes?(types, parameters, given) do
    length(parameters) <= length(given) and
      parameters |> Enum.zip(given) |> Enum.all?(fn {a, b} -> related?(types, a, b) end)
  end

  # Whether an object may be of both types, as far as they are known.
  defp related?(_types, type, type), do: true
  defp related?(_types, a, b) when a in @primitive or b in @primitive, do: false

  defp related?(types, a, b) do
    a in supertypes(types, b) or b in supertypes(types, a) or
      not (complete?(types, a) and complete?(types, b))
  end

  # Whether the method may fail with the exception or one below it.
  defp thrown?(java, types, thrown, class, method, exception) do
    declared = thrown[class.key][Java.signature(method)] || []
    above = supertypes(types, exception)

    cond do
      not complete?(types, exception) -> true
      Enum.any?(@unchecked, &(&1 in above or exception in supertypes(types, &1))) -> true
      Java.has?(java, Java.annotations(class), "kotlin.Metadata") -> true
      true -> Enum.any?(declared, &related?(types, &1, exception))
    end
  end

  defp supertypes(types, name), do: (Types.get(types, name) || %{supertypes: []}).supertypes
  defp complete?(types, name), do: match?(%{complete: true}, Types.get(types, name))
end

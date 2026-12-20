# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJavaArchive.Signature do
  @moduledoc """
  Reads generic signatures (the `Signature` attribute, JVM specification
  4.7.9.1), written as in Java source: of a class into its generic super
  class and interfaces, of a field into its type, and of a method into the
  types of its parameters and its result.

  Class names are binary names in dotted form, as elsewhere in
  `SdmapJavaArchive`; the type arguments of a nested class follow the class
  they belong to, such as `com.example.Outer<T>$Inner<U>`. Type variables
  are written by name, wildcards as `?`, `? extends X` and `? super X`,
  arrays with `[]`.

  Signatures are untrusted input. Type arguments nested deeper than #{32}
  levels, and anything that does not follow the grammar, give `:error`.
  """

  @max_depth 32

  @base %{
    ?B => "byte",
    ?C => "char",
    ?D => "double",
    ?F => "float",
    ?I => "int",
    ?J => "long",
    ?S => "short",
    ?Z => "boolean"
  }

  @typedoc """
  The type parameters of a class (their names, in order), its generic
  super class (`nil` for none) and interfaces.
  """
  @type class_signature :: %{
          type_parameters: [String.t()],
          super: String.t() | nil,
          interfaces: [String.t()]
        }

  @doc """
  Reads a class signature.

      iex> SdmapJavaArchive.Signature.class(
      ...>   "Ljava/lang/Object;Lorg/springframework/data/repository/CrudRepository<Lcom/x/Owner;Ljava/lang/Long;>;"
      ...> )
      {:ok,
       %{
         type_parameters: [],
         super: "java.lang.Object",
         interfaces: ["org.springframework.data.repository.CrudRepository<com.x.Owner, java.lang.Long>"]
       }}
      iex> SdmapJavaArchive.Signature.class("<T:Ljava/lang/Object;ID::Ljava/io/Serializable;>Lcom/x/Base<TT;>;")
      {:ok, %{type_parameters: ["T", "ID"], super: "com.x.Base<T>", interfaces: []}}
      iex> SdmapJavaArchive.Signature.class("Lcom/x/Box<*+[ILcom/x/A$B<-TK;>;>;")
      {:ok,
       %{
         type_parameters: [],
         super: "com.x.Box<?, ? extends int[], com.x.A$B<? super K>>",
         interfaces: []
       }}
      iex> SdmapJavaArchive.Signature.class("Lcom/x/Box<>;")
      :error
  """
  @spec class(String.t()) :: {:ok, class_signature()} | :error
  def class(signature) do
    with {:ok, names, rest} <- class_type_parameters(signature),
         {:ok, super, rest} <- class_type(rest, 0),
         {:ok, interfaces} <- interfaces(rest, []) do
      {:ok, %{type_parameters: names, super: super, interfaces: interfaces}}
    end
  end

  @typedoc """
  The generic types of a method's parameters and result (`void` for
  none), as its signature names them. A signature may leave out
  parameters that the descriptor has, such as the outer instance of an
  inner class's constructor.
  """
  @type method_signature :: %{parameters: [String.t()], returns: String.t()}

  @doc """
  Reads a field signature: the field's generic type.

      iex> SdmapJavaArchive.Signature.field("Ljava/util/List<Lcom/x/Pet;>;")
      {:ok, "java.util.List<com.x.Pet>"}
      iex> SdmapJavaArchive.Signature.field("TT;")
      {:ok, "T"}
      iex> SdmapJavaArchive.Signature.field("Ljava/util/List<Lcom/x/Pet;>;x")
      :error
  """
  @spec field(String.t()) :: {:ok, String.t()} | :error
  def field(signature) do
    case reference_type(signature, 0) do
      {:ok, type, ""} -> {:ok, type}
      _ -> :error
    end
  end

  @doc """
  Reads a method signature: the generic types of its parameters and its
  result. Type parameters and thrown types are skipped.

      iex> SdmapJavaArchive.Signature.method(
      ...>   "<T:Ljava/lang/Object;>(Ljava/util/List<TT;>;I)Ljava/util/Optional<TT;>;^Ljava/io/IOException;"
      ...> )
      {:ok, %{parameters: ["java.util.List<T>", "int"], returns: "java.util.Optional<T>"}}
      iex> SdmapJavaArchive.Signature.method("(Ljava/util/Map<Ljava/lang/String;[J>;)V")
      {:ok, %{parameters: ["java.util.Map<java.lang.String, long[]>"], returns: "void"}}
      iex> SdmapJavaArchive.Signature.method("(I")
      :error
  """
  @spec method(String.t()) :: {:ok, method_signature()} | :error
  def method(signature) do
    with {:ok, "(" <> rest} <- type_parameters(signature),
         {:ok, params, rest} <- parameters(rest, []),
         {:ok, returns, rest} <- result(rest),
         {:ok, ""} <- throws(rest) do
      {:ok, %{parameters: params, returns: returns}}
    else
      _ -> :error
    end
  end

  defp parameters(")" <> rest, acc), do: {:ok, Enum.reverse(acc), rest}

  defp parameters(rest, acc) do
    case java_type(rest, 0) do
      {:ok, type, rest} -> parameters(rest, [type | acc])
      :error -> :error
    end
  end

  defp result("V" <> rest), do: {:ok, "void", rest}
  defp result(rest), do: java_type(rest, 0)

  defp throws(""), do: {:ok, ""}

  defp throws("^" <> rest) do
    case reference_type(rest, 0) do
      {:ok, _type, rest} -> throws(rest)
      :error -> :error
    end
  end

  defp throws(_rest), do: :error

  defp interfaces("", acc), do: {:ok, Enum.reverse(acc)}

  defp interfaces(rest, acc) do
    case class_type(rest, 0) do
      {:ok, type, rest} -> interfaces(rest, [type | acc])
      :error -> :error
    end
  end

  # The names of a class's type parameters; their bounds are not needed.
  defp class_type_parameters("<>" <> _), do: :error
  defp class_type_parameters("<" <> rest), do: parameter_names(rest, [])
  defp class_type_parameters(rest), do: {:ok, [], rest}

  defp parameter_names(">" <> rest, acc), do: {:ok, Enum.reverse(acc), rest}

  defp parameter_names(rest, acc) when length(acc) < @max_depth do
    with {:ok, name, ":" <> rest} <- identifier(rest, ":"),
         {:ok, rest} <- class_bound(rest),
         {:ok, rest} <- skip_interface_bounds(rest) do
      parameter_names(rest, [name | acc])
    else
      _ -> :error
    end
  end

  defp parameter_names(_rest, _acc), do: :error

  defp skip_interface_bounds(":" <> rest) do
    case reference_type(rest, 0) do
      {:ok, _type, rest} -> skip_interface_bounds(rest)
      :error -> :error
    end
  end

  defp skip_interface_bounds(rest), do: {:ok, rest}

  # `<T:bound:bound U::bound>`: skipped, the bounds are not needed.
  defp type_parameters("<>" <> _), do: :error
  defp type_parameters("<" <> rest), do: type_parameter(rest)
  defp type_parameters(rest), do: {:ok, rest}

  defp type_parameter(">" <> rest), do: {:ok, rest}

  defp type_parameter(rest) do
    with {:ok, _name, ":" <> rest} <- identifier(rest, ":"),
         {:ok, rest} <- class_bound(rest) do
      interface_bounds(rest)
    else
      _ -> :error
    end
  end

  defp class_bound(":" <> _ = rest), do: {:ok, rest}
  defp class_bound(">" <> _ = rest), do: {:ok, rest}

  defp class_bound(rest) do
    case reference_type(rest, 0) do
      {:ok, _type, rest} -> {:ok, rest}
      :error -> :error
    end
  end

  defp interface_bounds(":" <> rest) do
    case reference_type(rest, 0) do
      {:ok, _type, rest} -> interface_bounds(rest)
      :error -> :error
    end
  end

  defp interface_bounds(rest), do: type_parameter(rest)

  defp reference_type(_rest, depth) when depth > @max_depth, do: :error
  defp reference_type("L" <> _ = rest, depth), do: class_type(rest, depth)

  defp reference_type("T" <> rest, _depth) do
    case identifier(rest, ";") do
      {:ok, name, ";" <> rest} -> {:ok, name, rest}
      _ -> :error
    end
  end

  defp reference_type("[" <> rest, depth) do
    case java_type(rest, depth) do
      {:ok, type, rest} -> {:ok, type <> "[]", rest}
      :error -> :error
    end
  end

  defp reference_type(_rest, _depth), do: :error

  defp java_type(<<c, rest::binary>>, _depth) when is_map_key(@base, c),
    do: {:ok, Map.fetch!(@base, c), rest}

  defp java_type(rest, depth), do: reference_type(rest, depth)

  # `Lpkg/Outer<args>.Inner<args>;`, written `pkg.Outer<args>$Inner<args>`.
  defp class_type("L" <> rest, depth), do: class_segments(rest, depth, [])
  defp class_type(_rest, _depth), do: :error

  defp class_segments(rest, depth, acc) do
    with {:ok, name, rest} <- identifier(rest, "<.;"),
         {:ok, args, rest} <- type_arguments(rest, depth) do
      segment = String.replace(name, "/", ".") <> args

      case rest do
        ";" <> rest -> {:ok, Enum.join(Enum.reverse([segment | acc]), "$"), rest}
        "." <> rest -> class_segments(rest, depth, [segment | acc])
        _ -> :error
      end
    end
  end

  defp type_arguments("<" <> rest, depth), do: type_argument(rest, depth + 1, [])
  defp type_arguments(rest, _depth), do: {:ok, "", rest}

  defp type_argument(_rest, depth, _acc) when depth > @max_depth, do: :error

  defp type_argument(">" <> rest, _depth, [_ | _] = acc),
    do: {:ok, "<" <> Enum.join(Enum.reverse(acc), ", ") <> ">", rest}

  defp type_argument("*" <> rest, depth, acc), do: type_argument(rest, depth, ["?" | acc])

  defp type_argument("+" <> rest, depth, acc), do: bounded(rest, depth, acc, "? extends ")
  defp type_argument("-" <> rest, depth, acc), do: bounded(rest, depth, acc, "? super ")

  defp type_argument(rest, depth, acc) do
    case reference_type(rest, depth) do
      {:ok, type, rest} -> type_argument(rest, depth, [type | acc])
      :error -> :error
    end
  end

  defp bounded(rest, depth, acc, prefix) do
    case reference_type(rest, depth) do
      {:ok, type, rest} -> type_argument(rest, depth, [prefix <> type | acc])
      :error -> :error
    end
  end

  # A non-empty identifier up to one of the `stops` characters.
  defp identifier(text, stops) do
    stop = :binary.bin_to_list(stops)

    case :binary.match(text, Enum.map(stop, &<<&1>>)) do
      {0, _} -> :error
      {pos, _} -> {:ok, binary_part(text, 0, pos), binary_part(text, pos, byte_size(text) - pos)}
      :nomatch -> :error
    end
  end
end

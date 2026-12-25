# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJavaArchive.Descriptor do
  @moduledoc """
  Reads Java type descriptors, such as `Ljava/lang/String;` or
  `(IJ[Ljava/lang/Object;)V`, into readable type names.
  """

  @primitives %{
    ?B => "byte",
    ?C => "char",
    ?D => "double",
    ?F => "float",
    ?I => "int",
    ?J => "long",
    ?S => "short",
    ?Z => "boolean",
    ?V => "void"
  }

  @doc """
  The readable type of a field descriptor.

      iex> SdmapJavaArchive.Descriptor.field("[[Ljava/util/Map$Entry;")
      {:ok, "java.util.Map$Entry[][]"}
  """
  @spec field(String.t()) :: {:ok, String.t()} | :error
  def field(descriptor) do
    case type(descriptor) do
      {:ok, type, ""} -> {:ok, type}
      _ -> :error
    end
  end

  @doc """
  The readable parameter types and return type of a method descriptor.

      iex> SdmapJavaArchive.Descriptor.method("(JLjava/lang/String;)Ljava/util/List;")
      {:ok, {["long", "java.lang.String"], "java.util.List"}}
  """
  @spec method(String.t()) :: {:ok, {[String.t()], String.t()}} | :error
  def method("(" <> rest), do: params(rest, [])
  def method(_), do: :error

  @doc """
  The classes a descriptor mentions, as dotted names, without primitives and
  array brackets.

      iex> SdmapJavaArchive.Descriptor.classes("([Lcom/a/B;I)Lcom/a/C;")
      ["com.a.B", "com.a.C"]
  """
  @spec classes(String.t()) :: [String.t()]
  def classes(descriptor), do: classes(descriptor, [])

  # Each `L` up to the next `;`, with at least one byte between, from left
  # to right; an `L` without one is skipped.
  defp classes(<<?L, rest::binary>>, acc) do
    case :binary.match(rest, ";") do
      {0, _} ->
        classes(rest, acc)

      {pos, 1} ->
        <<name::binary-size(^pos), ?;, tail::binary>> = rest
        classes(tail, [internal_to_dotted(name) | acc])

      :nomatch ->
        Enum.reverse(acc)
    end
  end

  defp classes(<<_, rest::binary>>, acc), do: classes(rest, acc)
  defp classes(<<>>, acc), do: Enum.reverse(acc)

  @doc """
  Turns an internal class name (`java/lang/String`) or an array class name
  (`[Ljava/lang/String;`) into the dotted name of the class, without array
  brackets. Returns `nil` for arrays of primitives.
  """
  @spec class_name(String.t()) :: String.t() | nil
  def class_name("[" <> _ = array) do
    case classes(array) do
      [name] -> name
      [] -> nil
    end
  end

  def class_name(internal), do: internal_to_dotted(internal)

  @qualified_name ~r/[\p{L}_$][\p{L}\p{N}_$]*(?:\.[\p{L}_$][\p{L}\p{N}_$]*)*/u

  @doc """
  The name of a dotted Java type as the source writes it, without
  packages: a nested class with the classes around it, and type arguments
  and array brackets kept, each type with its simple name.

      iex> SdmapJavaArchive.Descriptor.simple_name("java.util.Map$Entry[]")
      "Map.Entry[]"

      iex> SdmapJavaArchive.Descriptor.simple_name("org.x.AfterSaveEvent<com.example.Order>")
      "AfterSaveEvent<Order>"
  """
  @spec simple_name(String.t()) :: String.t()
  def simple_name(type) do
    Regex.replace(@qualified_name, type, fn name ->
      name |> String.split(".") |> List.last() |> String.replace("$", ".")
    end)
  end

  defp internal_to_dotted(name), do: String.replace(name, "/", ".")

  defp params(")" <> ret, acc) do
    case field(ret) do
      {:ok, type} -> {:ok, {Enum.reverse(acc), type}}
      :error -> :error
    end
  end

  defp params(rest, acc) do
    case type(rest) do
      {:ok, type, rest} -> params(rest, [type | acc])
      :error -> :error
    end
  end

  defp type("[" <> rest) do
    case type(rest) do
      {:ok, type, rest} -> {:ok, type <> "[]", rest}
      :error -> :error
    end
  end

  defp type("L" <> rest) do
    case String.split(rest, ";", parts: 2) do
      [name, rest] when name != "" -> {:ok, internal_to_dotted(name), rest}
      _ -> :error
    end
  end

  defp type(<<c, rest::binary>>) when is_map_key(@primitives, c), do: {:ok, @primitives[c], rest}
  defp type(_), do: :error
end

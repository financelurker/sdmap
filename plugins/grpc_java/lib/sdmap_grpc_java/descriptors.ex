# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapGrpcJava.Descriptors do
  @moduledoc """
  The `.proto` files behind generated Java code, read from the descriptors
  that protoc embeds in it.

  For each `.proto` file, protoc's Java generator writes an outer class
  (`java_outer_classname`, such as `GreeterProto`) whose static
  initializer passes the serialized `FileDescriptorProto` to
  `com.google.protobuf.Descriptors.FileDescriptor.internalBuildGeneratedFileFrom`,
  as string constants in which each character is one byte. This module
  joins those constants and decodes them with
  `SdmapProtobufWire.FileDescriptor`; it never loads or runs the class.

  The messages and enums of a file are its data types (`data_types/1`):
  their full names, fields and values come from the descriptor, and so
  does the name of the Java class generated for each, by protoc's rules
  (`java_package`, `java_outer_classname`, `java_multiple_files`).
  """

  alias SdmapJavaArchive.ClassFile
  alias SdmapProtobufWire.FileDescriptor

  @build "internalBuildGeneratedFileFrom"
  @file_descriptor "com.google.protobuf.Descriptors$FileDescriptor"

  @typedoc "A file descriptor and the outer class that holds it."
  @type file :: %{class: String.t(), file: FileDescriptor.t()}

  @typedoc """
  A message or enum: its full name, `kind` (`message` or `enum`), the
  `.proto` file, the generated Java class, and its fields or values as
  the specification's attribute `grpc` holds them.
  """
  @type data_type :: %{
          name: String.t(),
          kind: String.t(),
          file: String.t(),
          java_class: String.t(),
          fields: [map()] | nil,
          values: [map()] | nil
        }

  @doc "Whether a class file's bytes may hold an embedded descriptor."
  @spec candidate?(binary()) :: boolean()
  def candidate?(bytes), do: :binary.match(bytes, @build) != :nomatch

  @doc """
  The file descriptors embedded in `classes`, by class name, and the
  classes whose descriptor cannot be read, with the reason; both sorted.
  """
  @spec read([ClassFile.t()]) :: {[file()], [{String.t(), term()}]}
  def read(classes) do
    results =
      for c <- Enum.sort_by(classes, & &1.name),
          m <- c.methods,
          m.name == "<clinit>",
          parts = embedded(m.sequence),
          parts != nil,
          do: {c.name, decode(parts)}

    files = for {class, {:ok, file}} <- results, do: %{class: class, file: file}
    problems = for {class, {:error, reason}} <- results, do: {class, reason}
    {files, problems}
  end

  # The string constants before the call that builds the descriptor.
  defp embedded(sequence) do
    {before, after_} =
      Enum.split_while(sequence, &(not match?({:call, {@file_descriptor, @build, _}}, &1)))

    if after_ == [], do: nil, else: for({:string, s} <- before, do: s)
  end

  defp decode(parts) do
    bytes = Enum.map(parts, &:unicode.characters_to_binary(&1, :utf8, :latin1))

    if Enum.all?(bytes, &is_binary/1),
      do: FileDescriptor.decode(IO.iodata_to_binary(bytes)),
      else: {:error, :not_a_descriptor}
  end

  @doc """
  The messages and enums of `files`, sorted by name; the first file wins
  if two declare the same name. Map entry messages are left out, as
  `SdmapProtobufWire.FileDescriptor` leaves them out.
  """
  @spec data_types([file()]) :: [data_type()]
  def data_types(files) do
    for(%{file: f} <- files, t <- types(f), do: t)
    |> Enum.uniq_by(& &1.name)
    |> Enum.sort_by(& &1.name)
  end

  defp types(file) do
    messages =
      for m <- file.messages,
          do: %{
            name: m.name,
            kind: "message",
            file: file.name,
            java_class: java_class(file, m.name),
            fields: Enum.map(m.fields, &field/1),
            values: nil
          }

    enums =
      for e <- file.enums,
          do: %{
            name: e.name,
            kind: "enum",
            file: file.name,
            java_class: java_class(file, e.name),
            fields: nil,
            values: for(v <- e.values, do: %{"name" => v.name, "number" => v.number})
          }

    messages ++ enums
  end

  defp field(f) do
    base = %{"name" => f.name, "number" => f.number, "type" => f.type, "label" => f.label}
    base = if f.key_type, do: Map.put(base, "key_type", f.key_type), else: base
    base = if f.kind != :scalar and f.type != "", do: Map.put(base, "ref", f.type), else: base

    if f.kind == :enum and f.label == "optional",
      do: Map.put(base, "always_set", true),
      else: base
  end

  @doc """
  The Java class that protoc generates for a message or enum of `file`,
  by its full name: in `java_package` (else the proto package), on its
  own with `java_multiple_files`, else nested in the outer class; nested
  types are nested classes.

      iex> file = %{package: "p.v1", java_package: "com.x", java_outer_classname: "PProto",
      ...>   java_multiple_files: true, name: "p.proto", messages: [], enums: [], services: []}
      iex> SdmapGrpcJava.Descriptors.java_class(file, "p.v1.Order.Line")
      "com.x.Order$Line"
      iex> SdmapGrpcJava.Descriptors.java_class(%{file | java_multiple_files: false}, "p.v1.Order")
      "com.x.PProto$Order"
  """
  @spec java_class(FileDescriptor.t(), String.t()) :: String.t()
  def java_class(file, full_name) do
    relative =
      if file.package == "",
        do: full_name,
        else: String.replace_prefix(full_name, file.package <> ".", "")

    nested = String.replace(relative, ".", "$")
    package = file.java_package || file.package
    prefix = if package == "", do: "", else: package <> "."

    if file.java_multiple_files,
      do: prefix <> nested,
      else: prefix <> outer_classname(file) <> "$" <> nested
  end

  # protoc's default: the file's base name in camel case, with
  # `OuterClass` appended if a top-level type has that name.
  defp outer_classname(%{java_outer_classname: name}) when is_binary(name), do: name

  defp outer_classname(file) do
    base =
      file.name
      |> Path.basename(".proto")
      |> String.split(~r/[^A-Za-z0-9]+/, trim: true)
      |> Enum.map_join(fn part ->
        {first, rest} = String.split_at(part, 1)
        String.upcase(first) <> rest
      end)

    top =
      for t <- file.messages ++ file.enums ++ file.services,
          not String.contains?(String.replace_prefix(t.name, file.package <> ".", ""), "."),
          do: t.name |> String.split(".") |> List.last()

    if base in top, do: base <> "OuterClass", else: base
  end

  @doc """
  The requested and responded message of each gRPC method of `files`,
  by address (`package.Service/Method`).
  """
  @spec messages_by_address([file()]) :: %{String.t() => {String.t(), String.t()}}
  def messages_by_address(files) do
    for %{file: f} <- files,
        s <- f.services,
        m <- s.methods,
        into: %{},
        do: {SdmapSpec.Contract.grpc_address(s.name, m.name), {m.input, m.output}}
  end
end

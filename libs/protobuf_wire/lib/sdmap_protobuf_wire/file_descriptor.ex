# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapProtobufWire.FileDescriptor do
  @moduledoc """
  Reads a serialized `google.protobuf.FileDescriptorProto`: what a `.proto`
  file declares, as protoc embeds it in the code it generates.

  The result holds the file's name, package and syntax, its Java options,
  its messages and enums (nested ones too, by full name, in the order of
  the file, parents before their nested types) and its services with
  their methods. Map fields get the label `map` with their key and value
  types; the entry messages that protoc generates for them are not listed.
  Type names are full names without the leading dot.

  Only the parts of the descriptor listed here are read; others (options
  besides the Java ones, extensions, source info) are skipped. The input
  is untrusted: `max_size` (default 4 MiB) limits its size, `max_depth`
  (default 32) the nesting of message types and `max_fields` (default
  100,000) the fields of each message of the descriptor.
  """

  @typedoc """
  A field of a message. `kind` says what its `type` (of a map, that of
  its values) is: a scalar, or the full name of a message or enum.
  """
  @type field :: %{
          name: String.t(),
          number: non_neg_integer(),
          label: String.t(),
          type: String.t(),
          kind: :scalar | :message | :enum,
          key_type: String.t() | nil
        }

  @typedoc "A message type, by full name."
  @type message :: %{name: String.t(), fields: [field()]}

  @typedoc "An enum type, by full name, with its values."
  @type enum :: %{name: String.t(), values: [%{name: String.t(), number: integer()}]}

  @typedoc "A method of a service; types are full names."
  @type method :: %{
          name: String.t(),
          input: String.t(),
          output: String.t(),
          client_streaming: boolean(),
          server_streaming: boolean()
        }

  @typedoc "A service, by full name."
  @type service :: %{name: String.t(), methods: [method()]}

  @typedoc "A file descriptor."
  @type t :: %{
          name: String.t(),
          package: String.t(),
          syntax: String.t(),
          java_package: String.t() | nil,
          java_outer_classname: String.t() | nil,
          java_multiple_files: boolean(),
          messages: [message()],
          enums: [enum()],
          services: [service()]
        }

  @scalars %{
    1 => "double",
    2 => "float",
    3 => "int64",
    4 => "uint64",
    5 => "int32",
    6 => "fixed64",
    7 => "fixed32",
    8 => "bool",
    9 => "string",
    10 => "group",
    12 => "bytes",
    13 => "uint32",
    15 => "sfixed32",
    16 => "sfixed64",
    17 => "sint32",
    18 => "sint64"
  }
  @labels %{1 => "optional", 2 => "required", 3 => "repeated"}

  @doc """
  The file descriptor serialized in `bytes`.

      iex> bytes = <<10, 7, "a.proto", 18, 1, "p", 34, 12, 10, 1, "M", 18, 7,
      ...>   10, 1, "x", 24, 1, 40, 9>>
      iex> {:ok, file} = SdmapProtobufWire.FileDescriptor.decode(bytes)
      iex> {file.name, file.syntax, file.messages}
      {"a.proto", "proto2",
       [%{name: "p.M", fields: [%{name: "x", number: 1, label: "optional", type: "string", kind: :scalar, key_type: nil}]}]}
  """
  @spec decode(binary(), keyword()) :: {:ok, t()} | {:error, SdmapProtobufWire.reason()}
  def decode(bytes, opts \\ []) when is_binary(bytes) do
    limits = %{
      max_fields: Keyword.get(opts, :max_fields, 100_000),
      max_depth: Keyword.get(opts, :max_depth, 32)
    }

    if byte_size(bytes) > Keyword.get(opts, :max_size, 4 * 1024 * 1024),
      do: {:error, :too_large},
      else: file(bytes, limits)
  end

  defp file(bytes, limits) do
    with {:ok, fields} <- fields(bytes, limits),
         {:ok, name} <- string(fields, 1),
         {:ok, package} <- string(fields, 2),
         {:ok, syntax} <- string(fields, 12),
         {:ok, options} <- java_options(fields, limits),
         package = package || "",
         {:ok, types} <- each(fields, 4, &message(&1, package, 1, limits)),
         {:ok, enums} <- each(fields, 5, &enum(&1, package, limits)),
         {:ok, services} <- each(fields, 6, &service(&1, package, limits)) do
      {messages, nested_enums} = flatten(types)

      {:ok,
       Map.merge(options, %{
         name: name || "",
         package: package,
         syntax: syntax || "proto2",
         messages: messages,
         enums: enums ++ nested_enums,
         services: services
       })}
    end
  end

  defp java_options(fields, limits) do
    with {:ok, [bytes | _]} <- {:ok, lens(fields, 8)},
         {:ok, options} <- fields(bytes, limits),
         {:ok, java_package} <- string(options, 1),
         {:ok, outer} <- string(options, 8) do
      {:ok,
       %{
         java_package: java_package,
         java_outer_classname: outer,
         java_multiple_files: bool(options, 10)
       }}
    else
      {:ok, []} ->
        {:ok, %{java_package: nil, java_outer_classname: nil, java_multiple_files: false}}

      error ->
        error
    end
  end

  ## Messages

  # A message type with its nested types: {message, [nested], [enums]},
  # where the message keeps its map entry types until `flatten/1`.
  defp message(_bytes, _scope, depth, %{max_depth: max}) when depth > max,
    do: {:error, :too_deep}

  defp message(bytes, scope, depth, limits) do
    with {:ok, fields} <- fields(bytes, limits),
         {:ok, name} <- string(fields, 1),
         full = qualify(scope, name || ""),
         {:ok, own} <- each(fields, 2, &field(&1, limits)),
         {:ok, nested} <- each(fields, 3, &message(&1, full, depth + 1, limits)),
         {:ok, enums} <- each(fields, 4, &enum(&1, full, limits)),
         {:ok, map_entry} <- map_entry?(fields, limits) do
      {:ok, %{name: full, fields: own, nested: nested, enums: enums, map_entry: map_entry}}
    end
  end

  defp map_entry?(fields, limits) do
    case lens(fields, 7) do
      [] ->
        {:ok, false}

      [options | _] ->
        with {:ok, decoded} <- fields(options, limits), do: {:ok, bool(decoded, 7)}
    end
  end

  defp field(bytes, limits) do
    with {:ok, fields} <- fields(bytes, limits),
         {:ok, name} <- string(fields, 1),
         {:ok, type_name} <- string(fields, 6) do
      type = varint(fields, 5)

      {:ok,
       %{
         name: name || "",
         number: varint(fields, 3) || 0,
         label: Map.get(@labels, varint(fields, 4), "optional"),
         type: Map.get(@scalars, type) || strip(type_name) || "",
         kind: kind(type),
         key_type: nil
       }}
    end
  end

  defp kind(14), do: :enum
  defp kind(type) when is_map_key(@scalars, type), do: :scalar
  defp kind(_type), do: :message

  # Messages in the order of the file, parents before their nested types,
  # without map entries; their map fields resolved.
  defp flatten(types) do
    all = collect(types)
    entries = for m <- all, m.map_entry, into: %{}, do: {m.name, m}

    messages =
      for m <- all,
          not m.map_entry,
          do: %{name: m.name, fields: Enum.map(m.fields, &map_field(&1, entries))}

    {messages, Enum.flat_map(all, & &1.enums)}
  end

  defp collect(types), do: Enum.flat_map(types, &[&1 | collect(&1.nested)])

  defp map_field(%{label: "repeated", type: type} = field, entries) do
    case entries[type] do
      %{fields: entry} ->
        key = Enum.find(entry, &(&1.number == 1))
        value = Enum.find(entry, &(&1.number == 2))

        %{
          field
          | label: "map",
            key_type: key && key.type,
            type: (value && value.type) || "",
            kind: (value && value.kind) || :scalar
        }

      nil ->
        field
    end
  end

  defp map_field(field, _entries), do: field

  ## Enums and services

  defp enum(bytes, scope, limits) do
    with {:ok, fields} <- fields(bytes, limits),
         {:ok, name} <- string(fields, 1),
         {:ok, values} <- each(fields, 2, &enum_value(&1, limits)) do
      {:ok, %{name: qualify(scope, name || ""), values: values}}
    end
  end

  defp enum_value(bytes, limits) do
    with {:ok, fields} <- fields(bytes, limits),
         {:ok, name} <- string(fields, 1) do
      {:ok, %{name: name || "", number: int32(varint(fields, 2) || 0)}}
    end
  end

  defp service(bytes, scope, limits) do
    with {:ok, fields} <- fields(bytes, limits),
         {:ok, name} <- string(fields, 1),
         {:ok, methods} <- each(fields, 2, &method(&1, limits)) do
      {:ok, %{name: qualify(scope, name || ""), methods: methods}}
    end
  end

  defp method(bytes, limits) do
    with {:ok, fields} <- fields(bytes, limits),
         {:ok, name} <- string(fields, 1),
         {:ok, input} <- string(fields, 2),
         {:ok, output} <- string(fields, 3) do
      {:ok,
       %{
         name: name || "",
         input: strip(input) || "",
         output: strip(output) || "",
         client_streaming: bool(fields, 5),
         server_streaming: bool(fields, 6)
       }}
    end
  end

  ## Reading fields

  defp fields(bytes, limits), do: SdmapProtobufWire.decode(bytes, max_fields: limits.max_fields)

  # Applies `fun` to each length-delimited field `number`, in order.
  defp each(fields, number, fun) do
    fields
    |> lens(number)
    |> Enum.reduce_while({:ok, []}, fn bytes, {:ok, acc} ->
      case fun.(bytes) do
        {:ok, value} -> {:cont, {:ok, [value | acc]}}
        error -> {:halt, error}
      end
    end)
    |> case do
      {:ok, values} -> {:ok, Enum.reverse(values)}
      error -> error
    end
  end

  defp lens(fields, number), do: for({^number, {:len, bytes}} <- fields, do: bytes)

  # The last occurrence wins, as for any singular field.
  defp string(fields, number) do
    case List.last(lens(fields, number)) do
      nil -> {:ok, nil}
      s -> if String.valid?(s), do: {:ok, s}, else: {:error, {:bad_utf8, number}}
    end
  end

  defp varint(fields, number) do
    fields |> Enum.filter(&match?({^number, {:varint, _}}, &1)) |> List.last() |> varint_value()
  end

  defp varint_value({_, {:varint, v}}), do: v
  defp varint_value(nil), do: nil

  defp bool(fields, number), do: (varint(fields, number) || 0) != 0

  # An int32 is encoded as a 64-bit two's complement varint.
  defp int32(v) when v >= 0x8000_0000_0000_0000, do: v - 0x1_0000_0000_0000_0000
  defp int32(v), do: v

  defp strip("." <> name), do: name
  defp strip(name), do: name

  defp qualify("", name), do: name
  defp qualify(scope, name), do: scope <> "." <> name
end

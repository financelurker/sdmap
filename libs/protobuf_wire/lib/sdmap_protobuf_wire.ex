# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapProtobufWire do
  @moduledoc """
  A bounded reader of the
  [Protocol Buffers wire format](https://protobuf.dev/programming-guides/encoding/).

  `decode/2` reads the fields of one message without its schema;
  `SdmapProtobufWire.FileDescriptor` reads a serialized
  `google.protobuf.FileDescriptorProto`, as protoc embeds it in generated
  code.

  The input is untrusted: nothing raises, every reader has limits for the
  size of its input, the number of fields and the depth of nested
  messages, and a malformed input gives `{:error, reason}`.
  """

  @typedoc "A field's value as the wire format gives it."
  @type wire_value ::
          {:varint, non_neg_integer()} | {:i64, binary()} | {:len, binary()} | {:i32, binary()}

  @typedoc "A field: its number and value."
  @type field :: {pos_integer(), wire_value()}

  @typedoc "Why an input could not be read."
  @type reason ::
          :truncated
          | :bad_varint
          | :bad_field_number
          | {:unsupported_wire_type, 0..7}
          | :too_many_fields
          | :too_large
          | :too_deep
          | {:bad_utf8, pos_integer()}

  @default_max_fields 100_000

  @doc """
  The fields of a message, in the order of the input. `max_fields`
  (default #{@default_max_fields}) limits their number.

      iex> SdmapProtobufWire.decode(<<8, 150, 1, 18, 2, "hi">>)
      {:ok, [{1, {:varint, 150}}, {2, {:len, "hi"}}]}
      iex> SdmapProtobufWire.decode(<<18, 5, "hi">>)
      {:error, :truncated}
  """
  @spec decode(binary(), keyword()) :: {:ok, [field()]} | {:error, reason()}
  def decode(bytes, opts \\ []) when is_binary(bytes) do
    :sdmap_protobuf_wire_decoder.decode(
      bytes,
      Keyword.get(opts, :max_fields, @default_max_fields)
    )
  end
end

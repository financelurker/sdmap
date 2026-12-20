# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapProtobufWireTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  doctest SdmapProtobufWire

  test "reads every wire type" do
    bytes = <<8, 1, 17, 1::64-little, 26, 1, "a", 37, 7::32-little>>

    assert SdmapProtobufWire.decode(bytes) ==
             {:ok,
              [
                {1, {:varint, 1}},
                {2, {:i64, <<1::64-little>>}},
                {3, {:len, "a"}},
                {4, {:i32, <<7::32-little>>}}
              ]}
  end

  test "rejects malformed input" do
    assert SdmapProtobufWire.decode(<<8>>) == {:error, :truncated}
    assert SdmapProtobufWire.decode(<<9, 1, 2>>) == {:error, :truncated}

    assert SdmapProtobufWire.decode(
             <<8, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 1>>
           ) ==
             {:error, :bad_varint}

    assert SdmapProtobufWire.decode(<<0, 1>>) == {:error, :bad_field_number}
    assert SdmapProtobufWire.decode(<<11>>) == {:error, {:unsupported_wire_type, 3}}
    assert SdmapProtobufWire.decode(<<8, 1, 8, 2>>, max_fields: 1) == {:error, :too_many_fields}
  end

  property "reads back what it is given" do
    check all(
            values <- list_of(tuple({integer(1..1000), binary(max_length: 20)}), max_length: 20)
          ) do
      bytes =
        for {n, v} <- values, into: <<>> do
          varint(n * 8 + 2) <> varint(byte_size(v)) <> v
        end

      assert SdmapProtobufWire.decode(bytes) == {:ok, for({n, v} <- values, do: {n, {:len, v}})}
    end
  end

  defp varint(n) when n < 128, do: <<n>>
  defp varint(n), do: <<1::1, Bitwise.band(n, 127)::7>> <> varint(Bitwise.bsr(n, 7))
end

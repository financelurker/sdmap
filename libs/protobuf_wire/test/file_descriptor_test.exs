# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapProtobufWire.FileDescriptorTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias SdmapProtobufWire.FileDescriptor

  doctest FileDescriptor

  @shop File.read!(Path.expand("fixtures/shop.pb", __DIR__))
  @legacy File.read!(Path.expand("fixtures/legacy.pb", __DIR__))

  test "reads the file, its Java options and services" do
    {:ok, file} = FileDescriptor.decode(@shop)

    assert %{
             name: "shop.proto",
             package: "shop.v1",
             syntax: "proto3",
             java_package: "com.example.shop",
             java_outer_classname: "ShopProto",
             java_multiple_files: true
           } = file

    assert file.services == [
             %{
               name: "shop.v1.Orders",
               methods: [
                 %{
                   name: "Place",
                   input: "shop.v1.Order",
                   output: "shop.v1.Receipt",
                   client_streaming: false,
                   server_streaming: false
                 },
                 %{
                   name: "Watch",
                   input: "shop.v1.Order",
                   output: "shop.v1.Receipt",
                   client_streaming: true,
                   server_streaming: true
                 }
               ]
             }
           ]
  end

  test "reads messages with nested types and map fields, without map entries" do
    {:ok, file} = FileDescriptor.decode(@shop)

    assert Enum.map(file.messages, & &1.name) == [
             "shop.v1.Order",
             "shop.v1.Order.Line",
             "shop.v1.Receipt"
           ]

    [order | _] = file.messages

    assert order.fields == [
             %{
               name: "id",
               number: 1,
               label: "optional",
               type: "string",
               kind: :scalar,
               key_type: nil
             },
             %{
               name: "lines",
               number: 2,
               label: "repeated",
               type: "shop.v1.Order.Line",
               kind: :message,
               key_type: nil
             },
             %{
               name: "quantities",
               number: 3,
               label: "map",
               type: "int32",
               kind: :scalar,
               key_type: "string"
             },
             %{
               name: "status",
               number: 4,
               label: "optional",
               type: "shop.v1.Status",
               kind: :enum,
               key_type: nil
             },
             %{
               name: "note",
               number: 5,
               label: "optional",
               type: "string",
               kind: :scalar,
               key_type: nil
             }
           ]
  end

  test "reads enums, nested ones after the top-level ones, with negative values" do
    {:ok, file} = FileDescriptor.decode(@shop)

    assert file.enums == [
             %{
               name: "shop.v1.Status",
               values: [
                 %{name: "STATUS_UNSPECIFIED", number: 0},
                 %{name: "OPEN", number: 1},
                 %{name: "CLOSED", number: -1}
               ]
             },
             %{
               name: "shop.v1.Order.Line.Kind",
               values: [%{name: "KIND_UNSPECIFIED", number: 0}, %{name: "PHYSICAL", number: 1}]
             }
           ]
  end

  test "reads proto2 files" do
    {:ok, file} = FileDescriptor.decode(@legacy)
    assert file.syntax == "proto2"
    assert file.java_package == nil and file.java_multiple_files == false

    assert [%{name: "legacy.Ping", fields: [host, count]}] = file.messages
    assert %{label: "required", type: "string"} = host
    assert %{label: "optional", type: "uint32"} = count
  end

  test "keeps to its limits" do
    assert FileDescriptor.decode(@shop, max_size: 100) == {:error, :too_large}
    assert FileDescriptor.decode(@shop, max_depth: 1) == {:error, :too_deep}
    assert FileDescriptor.decode(@shop, max_fields: 3) == {:error, :too_many_fields}
  end

  test "rejects names that are not UTF-8" do
    assert FileDescriptor.decode(<<10, 2, 0xFF, 0xFE>>) == {:error, {:bad_utf8, 1}}
  end

  property "never raises on truncated or altered input" do
    check all(
            cut <- integer(0..(byte_size(@shop) - 1)),
            at <- integer(0..(byte_size(@shop) - 1)),
            byte <- integer(0..255)
          ) do
      truncated = binary_part(@shop, 0, cut)
      <<before::binary-size(^at), _, rest::binary>> = @shop
      altered = before <> <<byte>> <> rest

      for input <- [truncated, altered] do
        assert match?({:ok, %{}}, FileDescriptor.decode(input)) or
                 match?({:error, _}, FileDescriptor.decode(input))
      end
    end
  end

  property "never raises on random input" do
    check all(bytes <- binary(max_length: 64)) do
      result = FileDescriptor.decode(bytes)
      assert match?({:ok, %{}}, result) or match?({:error, _}, result)
    end
  end
end

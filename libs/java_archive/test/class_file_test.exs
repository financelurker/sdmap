# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmJavaArchive.ClassFileTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  import SdmJavaArchive.TestHelper

  alias SdmJavaArchive.{ClassFile, Descriptor, ModifiedUtf8, Zip}

  doctest Descriptor
  doctest ModifiedUtf8

  defp class_bytes(name) do
    jar = fixture()
    {:ok, entries, _} = Zip.entries(jar)

    entry =
      Enum.find(
        entries,
        &(&1.name == "BOOT-INF/classes/" <> String.replace(name, ".", "/") <> ".class")
      )

    {:ok, bytes} = Zip.read(jar, entry)
    bytes
  end

  test "reads class, fields, methods, annotations and calls" do
    {:ok, c} = ClassFile.parse(class_bytes("org.sdm.sample.owner.OwnerService"))
    assert c.name == "org.sdm.sample.owner.OwnerService"
    assert c.kind == "class"
    assert c.super == "java.lang.Object"

    assert c.annotations == [
             %{"type" => "org.springframework.stereotype.Service", "values" => %{}}
           ]

    greeting = Enum.find(c.fields, &(&1.name == "greeting"))

    assert greeting.annotations == [
             %{
               "type" => "org.springframework.beans.factory.annotation.Value",
               "values" => %{"value" => "${sample.greeting}"}
             }
           ]

    welcome = Enum.find(c.methods, &(&1.name == "welcome"))

    assert {"org.sdm.sample.owner.OwnerRepository", "findById", "(J)Ljava/util/Optional;"} in welcome.calls

    # The lambda body is reached through invokedynamic.
    assert Enum.any?(welcome.calls, fn {_, name, _} ->
             String.starts_with?(name, "lambda$welcome$")
           end)

    assert "org.sdm.greeting.Greeter" in c.references

    # `repository.findById(id).map(o -> …).orElse("")`, in this order.
    assert [
             {"org.sdm.sample.owner.OwnerRepository", "findById", "(J)Ljava/util/Optional;"},
             {_, "lambda$welcome$" <> _, _},
             {"java.util.Optional", "map", _},
             {"java.util.Optional", "orElse", _}
           ] = welcome.call_order

    assert Enum.sort(welcome.call_order) == welcome.calls

    # The same entries in bytecode order, with lambda targets marked.
    assert [
             {:call, {"org.sdm.sample.owner.OwnerRepository", "findById", _}},
             {:lambda, {_, "lambda$welcome$" <> _, _}},
             {:call, {"java.util.Optional", "map", _}},
             {:string, ""},
             {:call, {"java.util.Optional", "orElse", _}}
           ] = welcome.sequence
  end

  test "reads enum constants, arrays and parameter annotations" do
    {:ok, api} = ClassFile.parse(class_bytes("org.sdm.sample.owner.OwnerApi"))
    ping = Enum.find(api.methods, &(&1.name == "ping"))

    assert [
             %{
               "values" => %{
                 "method" => [
                   %{
                     "enum" => "org.springframework.web.bind.annotation.RequestMethod",
                     "constant" => "GET"
                   }
                 ]
               }
             }
           ] =
             ping.annotations

    assert ping.strings == ["pong"]

    {:ok, controller} = ClassFile.parse(class_bytes("org.sdm.sample.owner.OwnerController"))
    show = Enum.find(controller.methods, &(&1.name == "show"))

    assert show.parameter_annotations == [
             [
               %{
                 "type" => "org.springframework.web.bind.annotation.PathVariable",
                 "values" => %{"value" => "id"}
               }
             ]
           ]

    assert show.strings == ["owners/details"]
  end

  test "recognizes records and enums" do
    assert {:ok, %{kind: "record"}} = ClassFile.parse(class_bytes("org.sdm.sample.owner.Owner"))

    assert {:ok, %{kind: "enum"}} =
             ClassFile.parse(class_bytes("org.sdm.sample.owner.Owner$Status"))
  end

  test "decodes modified UTF-8 surrogate pairs and rejects broken ones" do
    # U+1F600 as two 3-byte surrogates.
    assert ModifiedUtf8.decode(<<0xED, 0xA0, 0xBD, 0xED, 0xB8, 0x80>>) == {:ok, "😀"}
    assert ModifiedUtf8.decode(<<0xED, 0xA0, 0xBD>>) == {:error, :invalid_modified_utf8}
    assert ModifiedUtf8.decode(<<0>>) == {:error, :invalid_modified_utf8}
  end

  test "reports malformed class files" do
    bytes = class_bytes("org.sdm.sample.owner.OwnerService")
    assert {:error, :not_a_class_file} = ClassFile.parse("nope")
    assert {:error, _} = ClassFile.parse(binary_part(bytes, 0, 100))
    assert {:error, _} = ClassFile.parse(bytes <> "x")
  end

  property "never raises on damaged class files" do
    bytes = class_bytes("org.sdm.sample.owner.OwnerApi")

    check all(
            pos <- integer(8..(byte_size(bytes) - 1)),
            byte <- integer(0..255),
            cut <- boolean(),
            max_runs: 500
          ) do
      damaged =
        binary_part(bytes, 0, pos) <>
          <<byte>> <> binary_part(bytes, pos + 1, byte_size(bytes) - pos - 1)

      damaged = if cut, do: binary_part(damaged, 0, pos), else: damaged

      case ClassFile.parse(damaged) do
        {:ok, %{name: name}} -> assert is_binary(name)
        {:error, reason} -> assert is_atom(reason)
      end
    end
  end
end

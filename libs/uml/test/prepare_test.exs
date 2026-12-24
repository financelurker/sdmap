# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapUml.PrepareTest do
  use ExUnit.Case, async: true

  import SdmapUml.TestHelper

  alias SdmapUml.Prepare

  doctest SdmapUml.Prepare

  test "only data types that name their class and builder have builders, the lowest id wins" do
    java = fn class -> %{"x" => %{"class" => class, "builder" => class <> "$Builder"}} end
    a = element("data_type", "grpc a.Hello", name: "Hello", attributes: java.("p.Hello"))
    b = element("data_type", "grpc b.Hello", name: "Greeting", attributes: java.("p.Hello"))
    plain = element("data_type", "grpc c.Bare", name: "Bare")
    class = element("unit", "p.Hello", name: "Hello")

    builders = Prepare.builders([b, plain, class, a])
    {winner, _} = Enum.min_by([{a.name, a.id}, {b.name, b.id}], &elem(&1, 1))

    assert builders == %{
             "p.Hello" => {winner, :message},
             "p.Hello$Builder" => {winner, :builder}
           }

    assert Prepare.builders(Enum.reverse([b, plain, class, a])) == builders
  end

  test "joins the messages of consecutive calls, built if any call builds" do
    assert Prepare.join([{"A", false}], [{"B", false}, {"A", true}]) ==
             [{"A", true}, {"B", false}]
  end

  test "a key without a method or of another class prepares nothing" do
    builders = %{"p.Hello$Builder" => {"Hello", :builder}}
    assert Prepare.step("p.Hello$Builder", builders) == nil
    assert Prepare.step("p.Other#build()V", builders) == nil

    assert Prepare.step("p.Hello$Builder#setName(Ljava/lang/String;)V", builders) ==
             {"Hello", false}
  end
end

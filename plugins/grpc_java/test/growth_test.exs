# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

Code.require_file("../../../spec/test/support/call_count.ex", __DIR__)

defmodule SdmapGrpcJava.GrowthTest do
  # Not async: call counts would include other tests.
  use ExUnit.Case, async: false

  alias SdmapGrpcJava.{Code, Fallback}
  alias SdmapSdk.{Analyzer.Input, Element}
  alias SdmapTest.CallCount

  # A server that registers n services, one after the other.
  defp server(n) do
    sequence =
      for i <- 1..n,
          call <- [
            {"p.Service#{i}", "<init>", "()V"},
            {"io.grpc.ServerBuilder", "addService", ""}
          ],
          do: {:call, call}

    [%{name: "p.Server", methods: [%{sequence: sequence}]}]
  end

  # n methods that each call a gRPC method of its own on a stub.
  defp callers(n) do
    artifact = Element.new("artifact", "app", "artifact", name: "app 1.0")

    methods =
      for i <- 1..n do
        requests = [%{"address" => "p.S#{i}/Get", "lines" => [1]}]

        Element.new("function", "app", "p.C#{i}#get()V",
          parent: artifact.id,
          attributes: %{"grpc" => %{"requests" => requests}}
        )
      end

    %Input{sources: [], read: nil, options: %{}, elements: [artifact | methods], links: []}
  end

  test "the services that a server registers are found in linear time" do
    assert Code.registered(server(3)) == MapSet.new(~w(p.Service1 p.Service2 p.Service3))
    [one, two] = for n <- [100, 200], do: calls(Code, fn -> Code.registered(server(n)) end)
    assert two < 2.5 * one
  end

  test "the fallback links requests in linear time" do
    [one, two] = for n <- [100, 200], do: calls(Fallback, fn -> Fallback.analyze(callers(n)) end)
    assert two < 2.5 * one
  end

  defp calls(module, fun), do: CallCount.total(module, fun)
end

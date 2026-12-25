# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapGrpcJava.Fallback do
  @moduledoc """
  The analyzer `grpc_fallback`: a request for each gRPC stub call that no
  other analyzer links, so that the call still leads to the code that may
  serve it.

  `grpc_java` records on each method the gRPC methods it calls on stubs
  (`grpc.requests`). Where the code or a framework names the channel, its
  analyzer links the request in the namespace of the channel's target.
  Where none does (a channel from a bean, a parameter or a factory of
  another class, a target that is not a constant), this analyzer runs
  after them all and links the method, for each called gRPC method that
  it has no `requests` link to in any namespace, to that gRPC method in
  the unknown namespace (`null`): `requests` with `heuristic: true` and
  the `lines` of the stub calls. A gRPC method of unknown namespace meets
  those of the same address in any namespace (the specification's
  "Matching contracts"), so the request reaches each service of the map
  that serves the method, as a possibility.

  The `operation` has the key that `grpc_java` gives a gRPC method of
  unknown namespace, in the source of the calling method, and `carries`
  its messages where their `data_type` elements are there.
  """

  @behaviour SdmapSdk.Analyzer

  alias SdmapSdk.{Analyzer.Contribution, Element, Link}
  alias SdmapSpec.Contract

  @impl true
  def type, do: "grpc_fallback"

  @impl true
  def sdk_version, do: "0.1.0"

  @impl true
  def requires, do: ["grpc_java"]

  @impl true
  def provides, do: []

  @doc """
  Links the calls of gRPC stubs that no other analyzer linked, after all
  analyzers that link gRPC requests.
  """
  @impl true
  def fills, do: ["carries:grpc", "operation:grpc", "requests:grpc"]

  @impl true
  def reads, do: ["artifact", "data_type", "function", "function.grpc"]

  @doc "Applies if a method calls gRPC methods on stubs."
  @impl true
  def applies?(input), do: Enum.any?(input.elements, &requests?/1)

  @impl true
  def validate_options(options) when map_size(options) == 0, do: :ok

  def validate_options(options),
    do:
      {:error,
       for(
         key <- options |> Map.keys() |> Enum.sort(),
         do: {"/" <> key, "is not an option of the grpc_fallback analyzer"}
       )}

  @impl true
  def analyze(input) do
    by_id = Map.new(input.elements, &{&1.id, &1})
    artifacts = for e <- input.elements, e.type == "artifact", into: %{}, do: {e.source, e}
    linked = linked(input.links, by_id)

    found =
      for method <- input.elements,
          requests?(method),
          artifact = artifacts[method.source],
          artifact != nil,
          request <- method.attributes["grpc"]["requests"],
          address = request["address"],
          is_binary(address) and String.contains?(address, "/"),
          not MapSet.member?(linked, {method.id, address}),
          do: {method, artifact, request}

    # Operations that an earlier analyzer made are linked to, not made again.
    operations =
      found
      |> Enum.map(fn {_, artifact, request} -> operation(artifact, request) end)
      |> Enum.uniq_by(& &1.id)
      |> Enum.reject(&Map.has_key?(by_id, &1.id))

    links =
      for {method, _, request} <- found do
        op = SdmapSpec.Id.element_id("operation", method.source, key(request["address"]))
        Link.new("requests", method.id, op, attributes(request))
      end

    carries =
      for op <- operations,
          address = op.attributes["contract"]["address"],
          request = Enum.find_value(found, fn {_, _, r} -> r["address"] == address && r end),
          link <- SdmapSdk.Grpc.carries(op, request["request"], request["response"], by_id),
          do: link

    {:ok,
     %Contribution{
       elements: Enum.sort_by(operations, & &1.id),
       links:
         (links ++ carries) |> Enum.uniq_by(&Link.sort_key/1) |> Enum.sort_by(&Link.sort_key/1),
       enrichments: [],
       diagnostics: []
     }}
  end

  defp requests?(%Element{type: "function", attributes: %{"grpc" => %{"requests" => [_ | _]}}}),
    do: true

  defp requests?(_element), do: false

  # The methods and the addresses of the gRPC methods they request.
  defp linked(links, by_id) do
    for %Link{type: "requests", from: from, to: to} <- links,
        %Element{attributes: %{"contract" => %{"technology" => "grpc", "address" => a}}} <-
          [by_id[to]],
        into: MapSet.new(),
        do: {from, a}
  end

  defp attributes(request) do
    case request["lines"] do
      [_ | _] = lines -> %{"heuristic" => true, "lines" => lines}
      _ -> %{"heuristic" => true}
    end
  end

  defp key(address), do: Contract.key("grpc", nil, address)

  defp operation(artifact, request) do
    address = request["address"]
    [service, method] = String.split(address, "/", parts: 2)

    grpc =
      for {k, v} <- [
            {"service", service},
            {"method", method},
            {"streaming", request["streaming"]}
          ],
          v != nil,
          into: %{},
          do: {k, v}

    Element.new("operation", artifact.source, key(address),
      name: SdmapSdk.Grpc.names(address)["short_name"],
      parent: artifact.id,
      layers: ["grpc"],
      attributes:
        Map.merge(SdmapSdk.Grpc.names(address), %{
          "contract" => Contract.attribute("call", "grpc", nil, address),
          "grpc" => grpc
        })
    )
  end
end

# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: Apache-2.0

defmodule SdmSdk.Grpc do
  @moduledoc """
  Helpers for the abstractions that the specification defines for the
  technology `grpc` (`spec/docs/technologies/grpc.md`, "Abstractions"),
  so that every analyzer that links gRPC services builds them the same
  way and arrives at the same ids.
  """

  alias SdmSdk.{Element, Link}

  @doc """
  The key of the service component of a class: `grpc <class name>`.

      iex> SdmSdk.Grpc.service_key("org.example.GreeterService")
      "grpc org.example.GreeterService"
  """
  @spec service_key(String.t()) :: String.t()
  def service_key(class), do: "grpc " <> class

  @doc """
  The service components for the `exposes` links among `links` that lead
  to `grpc` operations, with their `represents` links.

  There is one component per class that declares exposing methods. It
  represents those methods (not the class, which a bean may represent),
  and its attribute `grpc` holds the `services` of the gRPC methods they
  serve, sorted. `by_id` holds the elements of the map so far together
  with the new operations; `existing` are the links of the map so far.
  A component that the map already has is not created again, and a
  method that something already represents gets no second `represents`
  link. The result is sorted.
  """
  @spec services(Element.t(), [Link.t()], %{String.t() => Element.t()}, [Link.t()]) ::
          {[Element.t()], [Link.t()]}
  def services(artifact, links, by_id, existing) do
    represented = MapSet.new(for l <- existing, l.type == "represents", do: l.to)

    exposing =
      for l <- links,
          l.type == "exposes",
          %{type: "method", parent: parent} = method <- [by_id[l.from]],
          %{type: "class"} = class <- [by_id[parent]],
          %{attributes: %{"contract" => %{"technology" => "grpc", "address" => address}}} <-
            [by_id[l.to]],
          uniq: true,
          do: {class, method, address |> String.split("/") |> hd()}

    groups =
      exposing
      |> Enum.group_by(&elem(&1, 0))
      |> Enum.sort_by(fn {class, _} -> class.key end)

    results =
      for {class, uses} <- groups do
        component =
          Element.new("component", artifact.source, service_key(class.key),
            name: class.name,
            parent: artifact.id,
            layers: ["grpc"],
            attributes: %{
              "framework" => "grpc",
              "stereotypes" => ["grpc_service"],
              "grpc" => %{
                "services" => uses |> Enum.map(&elem(&1, 2)) |> Enum.uniq() |> Enum.sort()
              }
            }
          )

        represents =
          for m <- uses |> Enum.map(&elem(&1, 1)) |> Enum.uniq() |> Enum.sort_by(& &1.id),
              not MapSet.member?(represented, m.id),
              do: Link.new("represents", component.id, m.id)

        {if(Map.has_key?(by_id, component.id), do: [], else: [component]), represents}
      end

    {Enum.flat_map(results, &elem(&1, 0)), Enum.flat_map(results, &elem(&1, 1))}
  end
end

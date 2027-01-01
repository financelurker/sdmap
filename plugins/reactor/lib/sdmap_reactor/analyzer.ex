# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapReactor.Analyzer do
  @moduledoc """
  Analyzer `reactor`: code that uses [Project
  Reactor](https://projectreactor.io/), for each method the `jar` analyzer
  found.

  Each method that passes elements through operators of a `Mono` or `Flux`
  gets the attribute `steps` with a step `chain` of the layer `reactor`
  (`SdmapReactor.Operators`, `SdmapJavaArchive.Chains`).

  An artifact whose code names a `Mono` or `Flux` as the type of a field, a
  parameter or a result gets them in its attribute `containers`: a `Mono`
  holds one value, a `Flux` many.

  It has no options.
  """

  @behaviour SdmapSdk.Analyzer

  alias SdmapJavaArchive.{Chains, Containers, Unreadable}
  alias SdmapReactor.Operators
  alias SdmapSdk.{Analyzer.Contribution, Element, Enrichment}

  @containers %{
    "reactor.core.publisher.Mono" => %{"holds" => "one"},
    "reactor.core.publisher.Flux" => %{"holds" => "many"}
  }

  @impl true
  def type, do: "reactor"

  @impl true
  def sdk_version, do: "0.1.0"

  @impl true
  def requires, do: ["jar"]

  @impl true
  def provides, do: ["artifact.containers", "function.steps"]

  @impl true
  def reads, do: ["artifact", "function", "unit"]

  @doc "Applies if code calls a method of `Mono` or `Flux` or names one as a type."
  @impl true
  def applies?(input) do
    Enum.any?(input.elements, &uses?/1) or
      Containers.by_artifact(input.elements, @containers) != %{}
  end

  @impl true
  def validate_options(options) do
    errors =
      for key <- options |> Map.keys() |> Enum.sort(),
          do: {"/" <> key, "is not an option of the reactor analyzer"}

    if errors == [], do: :ok, else: {:error, errors}
  end

  @impl true
  def analyze(input), do: Unreadable.analyze(input, &analyzed/1)

  defp analyzed(input) do
    by_key =
      for %Element{type: "function"} = e <- input.elements,
          into: %{},
          do: {e.key, e.attributes}

    enrichments =
      for e <- Enum.sort_by(input.elements, & &1.id),
          uses?(e),
          steps = Map.get(e.attributes, "steps", []),
          flow = e.attributes["control_flow"],
          [_ | _] = chains <- [Chains.of(flow, steps, "reactor", Operators, &by_key[&1])],
          do: Enrichment.new(e.id, attributes: %{"steps" => chains})

    containers =
      for {id, containers} <- Enum.sort(Containers.by_artifact(input.elements, @containers)),
          do: Enrichment.new(id, attributes: %{"containers" => containers})

    {:ok, %Contribution{enrichments: enrichments ++ containers}}
  end

  defp uses?(%Element{type: "function", attributes: %{"control_flow" => %{"nodes" => nodes}}}),
    do: Enum.any?(nodes, &Operators.call?(&1["method"]))

  defp uses?(_element), do: false
end

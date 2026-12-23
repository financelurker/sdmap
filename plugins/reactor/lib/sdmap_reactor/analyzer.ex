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

  It has no options.
  """

  @behaviour SdmapSdk.Analyzer

  alias SdmapJavaArchive.Chains
  alias SdmapReactor.Operators
  alias SdmapSdk.{Analyzer.Contribution, Element, Enrichment}

  @impl true
  def type, do: "reactor"

  @impl true
  def sdk_version, do: "0.1.0"

  @impl true
  def requires, do: ["jar"]

  @impl true
  def provides, do: ["function.steps"]

  @impl true
  def reads, do: ["function"]

  @doc "Applies if code calls a method of `Mono` or `Flux`."
  @impl true
  def applies?(input), do: Enum.any?(input.elements, &uses?/1)

  @impl true
  def validate_options(options) do
    errors =
      for key <- options |> Map.keys() |> Enum.sort(),
          do: {"/" <> key, "is not an option of the reactor analyzer"}

    if errors == [], do: :ok, else: {:error, errors}
  end

  @impl true
  def analyze(input) do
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

    {:ok, %Contribution{enrichments: enrichments}}
  end

  defp uses?(%Element{type: "function", attributes: %{"control_flow" => %{"nodes" => nodes}}}),
    do: Enum.any?(nodes, &Operators.call?(&1["method"]))

  defp uses?(_element), do: false
end

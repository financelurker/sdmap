# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapUi.Analyzer do
  @moduledoc """
  Analyzer `ui`: the layer of user interfaces that is the same for every
  technology (`spec/docs/data-model.md`, "User interfaces" and "UI flow").
  Analyzers of a technology, such as `html`, deliver what can be operated
  and where: screens, areas, UI elements, the interactions they `offers`
  and the requests they send. This analyzer runs after them and reads
  only the map.

  ## Interactions

  An interaction's identity is its contract id: offers with the same
  binding (for `web`, the same request) are already one interaction,
  whichever analyzer found them (`SdmapSdk.Ui.interaction/5`). Nothing is
  merged by what interactions do.

  ## Flow

  From an interaction it goes to the elements that offer it, along their
  `requests` links to operations, to the code that `exposes` those
  operations (with the same contract id, or of the same technology and
  namespace with overlapping address patterns, by the rules of
  `SdmapSpec.Pattern` that also make `matches` links), to the templates that
  code `renders`, and to the screens and areas that `represents` them.
  The interaction `leads_to` each of them, with `heuristic: true` where each
  outcome that does is a guess.

  Where the code has views (the member `views` of one of its attributes,
  such as `spring.views`, `SdmapUi.Flow.views/1`), they win over `renders`:
  each view's `outcome` (`ok`, `error`) leads to the screens and areas
  showing the templates whose `view_name` is its target; a redirect or a
  forward to a path leads where the code serving `GET` of that path, in
  the same namespace, leads on success, at most #{3} redirects deep. An
  `error` from a check of the binding (`hasErrors()`, `rejectValue(…)`,
  `reject(…)`) has validation feedback from the backend.

  Which outcome a rendered template belongs to (a success, or a form
  shown again after a validation error) is not known from `renders`, and
  it is not guessed: for code without views the outcome is `unspecified`
  (`heuristic: true`). An interaction without outcomes gets the outcomes
  of its next states; one that has outcomes already keeps them, and gets
  `leads_to` links only for outcomes it has. An offer in a shared area holds on every screen that
  `includes` the area; its interaction leads to its next states once.

  ## Diagnostics

  `unserved_request`: an element that offers an interaction requests an
  operation that no code of the map serves, while code of the map serves
  other operations of the same technology and namespace (without such
  code, the backend is simply not in the map). It is recorded at the
  nearest screen or area of the element (in a shared area, once, at the
  area), with the element's location and the operation's address as
  `detail`. An address that an earlier analyzer could not resolve
  (`unresolved_address`) stays open: nothing is resolved here.

  Warnings: those of `SdmapSdk.Ui.contribute/4`.
  """

  @behaviour SdmapSdk.Analyzer

  alias SdmapSdk.{Analyzer.Contribution, Enrichment, Ui}
  alias SdmapUi.Flow

  @impl true
  def type, do: "ui"

  @impl true
  def sdk_version, do: "0.1.0"

  @impl true
  def requires, do: []

  @impl true
  def provides, do: ["area.diagnostics", "interaction.outcomes", "leads_to", "screen.diagnostics"]

  @doc """
  Reads what offers interactions and renders templates, whoever found
  it, and the `matches` of operations.
  """
  @impl true
  def reads,
    do: [
      "area",
      "exposes",
      "includes",
      "interaction",
      "matches",
      "function",
      "function.spring",
      "offers",
      "operation",
      "renders",
      "represents",
      "requests",
      "screen",
      "template",
      "ui_element"
    ]

  @doc "Applies if the map has an `interaction`."
  @impl true
  def applies?(input), do: Enum.any?(input.elements, &(&1.type == "interaction"))

  @impl true
  def validate_options(options) do
    errors =
      for key <- options |> Map.keys() |> Enum.sort(),
          do: {"/" <> key, "is not an option of the ui analyzer"}

    if errors == [], do: :ok, else: {:error, errors}
  end

  @impl true
  def analyze(input) do
    by_id = Map.new(input.elements, &{&1.id, &1})
    flow = Flow.build(input.elements, input.links, &input.progress.(&1, &2, "interactions"))
    {[], links, [], warnings} = Ui.contribute([], flow.leads_to, by_id, input.links)

    enrichments =
      Enum.map(flow.outcomes, fn {id, outcomes} ->
        Enrichment.new(id, attributes: %{"outcomes" => outcomes})
      end) ++
        Enum.map(flow.diagnostics, fn {id, diagnostics} ->
          Enrichment.new(id, attributes: %{"diagnostics" => diagnostics})
        end)

    {:ok,
     %Contribution{
       links: links,
       enrichments: Enum.sort_by(enrichments, & &1.element),
       diagnostics: warnings
     }}
  end
end

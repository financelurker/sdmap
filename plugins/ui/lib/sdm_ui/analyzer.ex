# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmUi.Analyzer do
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
  whichever analyzer found them (`SdmSdk.Ui.interaction/5`). Nothing is
  merged by what interactions do.

  ## Flow

  From an interaction it goes to the elements that offer it, along their
  `requests` links to operations, to the code that `exposes` those
  operations (with the same contract id, or of the same technology and
  namespace with overlapping address patterns, by the rules of
  `SdmSpec.Pattern` that also make `matches` links), to the templates that
  code `renders`, and to the screens and areas that `represents` them.
  The interaction `leads_to` each of them, with `heuristic: true`.

  Where the code has views (the member `views` of one of its attributes,
  such as `spring.views`, `SdmUi.Flow.views/1`), they win over `renders`:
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

  Warnings: those of `SdmSdk.Ui.contribute/4`.
  """

  @behaviour SdmSdk.Analyzer

  alias SdmSdk.{Analyzer.Contribution, Enrichment, Ui}
  alias SdmUi.Flow

  @impl true
  def type, do: "ui"

  @impl true
  def sdk_version, do: "0.1.0"

  @impl true
  def requires, do: []

  @doc """
  The analyzers that offer interactions or render templates: `html`,
  `js` and `spring`. One that does not run does not hold this one back.
  """
  @impl true
  def runs_after, do: ["html", "js", "spring"]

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
    flow = Flow.build(input.elements, input.links)
    input.progress.(1, 2, "steps")
    {[], links, [], warnings} = Ui.contribute([], flow.leads_to, by_id, input.links)
    input.progress.(2, 2, "steps")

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

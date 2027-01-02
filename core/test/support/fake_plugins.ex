# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapCore.Test.Connector do
  @moduledoc false
  @behaviour SdmapSdk.Connector

  @impl true
  def type, do: "fake"
  @impl true
  def sdk_version, do: "0.1.0"

  @impl true
  def validate_options(%{"items" => items}) when is_map(items), do: :ok
  def validate_options(_), do: {:error, [{"/items", "must be an object"}]}

  # Items come from the options: key => content. A key "fail" fails.
  @impl true
  def acquire(source) do
    items = source.options["items"]

    if Map.has_key?(items, "fail") do
      {:error, SdmapSdk.Diagnostic.error(:failed, "asked to fail")}
    else
      {:ok, items(items)}
    end
  end

  def items(items) do
    for {key, content} <- items do
      %SdmapSdk.Item{key: key, content: {:binary, content}, origin: "options", revision: "r1"}
    end
  end
end

defmodule SdmapCore.Test.PartsConnector do
  @moduledoc false
  @behaviour SdmapSdk.Connector

  @impl true
  def type, do: "parts"
  @impl true
  def sdk_version, do: "0.1.0"
  @impl true
  def validate_options(_), do: :ok

  # Parts of type "fake" from the options, as [name, items], and a warning.
  @impl true
  def acquire(source) do
    if source.options["fail"] do
      {:error, SdmapSdk.Diagnostic.error(:failed, "asked to fail")}
    else
      parts =
        for [name, items] <- source.options["parts"] do
          %{name: name, type: "fake", items: SdmapCore.Test.Connector.items(items)}
        end

      {:ok,
       %SdmapSdk.Acquisition{
         items: SdmapCore.Test.Connector.items(%{"pom" => ""}),
         parts: parts,
         diagnostics: [SdmapSdk.Diagnostic.warning(:part_missing, "a part is missing")]
       }}
    end
  end
end

defmodule SdmapCore.Test.Analyzer do
  @moduledoc false
  @behaviour SdmapSdk.Analyzer
  alias SdmapSdk.{Analyzer.Contribution, Element, Link}

  @impl true
  def type, do: "fake"
  @impl true
  def sdk_version, do: "0.1.0"
  @impl true
  def requires, do: []
  @impl true
  def provides, do: ["artifact", "unit", "references"]
  @impl true
  def reads, do: []
  @impl true
  def validate_options(_), do: :ok

  # One artifact per source; one class per item, whose content names the
  # class it references (if any), only possibly with the option `unsure`.
  # Reports progress per source.
  @impl true
  def analyze(input) do
    total = length(input.sources)

    found =
      for {s, done} <- Enum.with_index(input.sources, 1) do
        input.progress.(done, total, "sources")
        artifact = Element.new("artifact", s.id, "artifact", layers: [])

        classes =
          for item <- s.items do
            {:ok, content} = input.read.(s.id, item.key)

            {Element.new("unit", s.id, item.key,
               parent: artifact.id,
               layers: ["java"],
               attributes: %{"content" => content}
             ), content}
          end

        ids = Map.new(classes, fn {e, _} -> {e.key, e.id} end)

        links =
          for {e, ref} <- classes,
              Map.has_key?(ids, ref),
              do: Link.new("references", e.id, ids[ref], unsure(input.options))

        {[artifact | Enum.map(classes, &elem(&1, 0))], links}
      end

    {:ok,
     %Contribution{
       elements: Enum.flat_map(found, &elem(&1, 0)),
       links: Enum.flat_map(found, &elem(&1, 1)),
       diagnostics: [SdmapSdk.Diagnostic.warning(:note, "analyzed")]
     }}
  end

  defp unsure(%{"unsure" => true}), do: %{"heuristic" => true}
  defp unsure(_options), do: %{}
end

defmodule SdmapCore.Test.Dependent do
  @moduledoc false
  @behaviour SdmapSdk.Analyzer
  alias SdmapSdk.{Analyzer.Contribution, Element}

  @impl true
  def type, do: "dependent"
  @impl true
  def sdk_version, do: "0.1.0"
  @impl true
  def requires, do: ["fake"]
  @impl true
  def provides, do: ["function", "references"]
  @impl true
  def reads, do: ["unit"]
  @impl true
  def validate_options(_), do: :ok

  # A method under every class the fake analyzer found, and the links of
  # that analyzer once more, for sure.
  @impl true
  def analyze(input) do
    elements =
      for e <- input.elements, e.type == "unit" do
        Element.new("function", e.source, e.key <> "#run()V", parent: e.id, layers: ["java"])
      end

    links = for l <- input.links, l.type == "references", do: %{l | attributes: %{}}
    {:ok, %Contribution{elements: elements, links: links}}
  end
end

defmodule SdmapCore.Test.Crashing do
  @moduledoc false
  @behaviour SdmapSdk.Analyzer

  @impl true
  def type, do: "crashing"
  @impl true
  def sdk_version, do: "0.1.0"
  @impl true
  def requires, do: []
  @impl true
  def provides, do: []
  @impl true
  def reads, do: []
  @impl true
  def validate_options(_), do: :ok
  @impl true
  def analyze(_input), do: raise("boom")
end

defmodule SdmapCore.Test.Enricher do
  @moduledoc false
  @behaviour SdmapSdk.Analyzer
  alias SdmapSdk.{Analyzer.Contribution, Enrichment}

  @impl true
  def type, do: "enricher"
  @impl true
  def sdk_version, do: "0.1.0"
  @impl true
  def requires, do: ["fake"]
  @impl true
  def provides, do: ["unit.content", "unit.extra", "unit.java", "unit.role"]
  @impl true
  def reads, do: ["unit"]
  @impl true
  def validate_options(_), do: :ok

  # Enriches every class the fake analyzer found. The option "case" asks
  # for an invalid enrichment, or for elements without a name.
  @impl true
  def analyze(%{options: %{"case" => "nameless"}} = input) do
    elements =
      for %{type: "unit"} = e <- input.elements,
          do: SdmapSdk.Element.new("unit", e.source, e.key <> "$", name: "")

    {:ok, %Contribution{elements: elements}}
  end

  def analyze(input) do
    classes = for e <- input.elements, e.type == "unit", do: e
    {:ok, %Contribution{enrichments: enrichments(input.options["case"], classes)}}
  end

  defp enrichments("conflict", classes),
    do: for(c <- classes, do: Enrichment.new(c.id, attributes: %{"content" => "changed"}))

  defp enrichments("twice", classes),
    do: for(c <- classes, _ <- 1..2, do: Enrichment.new(c.id, attributes: %{"role" => "x"}))

  defp enrichments("unknown", _classes),
    do: [Enrichment.new(String.duplicate("0", 64), layers: ["extra"])]

  # An attribute that `provides/0` does not name.
  defp enrichments("undeclared", classes),
    do:
      for(c <- classes, do: Enrichment.new(c.id, attributes: %{"role" => "bean", "hidden" => 1}))

  defp enrichments("layer", classes),
    do: for(c <- classes, do: Enrichment.new(c.id, layers: ["Not A Layer"]))

  defp enrichments(_valid, classes) do
    for c <- classes do
      Enrichment.new(c.id, layers: ["extra", "java"], attributes: %{"role" => "bean"})
    end
  end
end

defmodule SdmapCore.Test.Screens do
  @moduledoc false
  # A screen with a diagnostic under every artifact the fake analyzer found.
  @behaviour SdmapSdk.Analyzer
  alias SdmapSdk.{Analyzer.Contribution, Ui}

  @impl true
  def type, do: "screens"
  @impl true
  def sdk_version, do: "0.1.0"
  @impl true
  def requires, do: ["fake"]
  @impl true
  def provides, do: ["screen"]
  @impl true
  def reads, do: ["artifact"]
  @impl true
  def validate_options(_), do: :ok

  @impl true
  def analyze(input) do
    screens =
      for e <- input.elements, e.type == "artifact" do
        Ui.screen(e, "index.html", %{kind: "page"},
          attributes: %{"diagnostics" => [Ui.diagnostic("malformed_markup", "screens", line: 9)]}
        )
      end

    {:ok, %Contribution{elements: screens}}
  end
end

defmodule SdmapCore.Test.Diagnoser do
  @moduledoc false
  # Adds diagnostics to the screens of the screens analyzer, in two
  # enrichments, one of them repeating what the screen has.
  @behaviour SdmapSdk.Analyzer
  alias SdmapSdk.{Analyzer.Contribution, Enrichment, Ui}

  @impl true
  def type, do: "diagnoser"
  @impl true
  def sdk_version, do: "0.1.0"
  @impl true
  def requires, do: ["screens"]
  @impl true
  def provides, do: ["screen.diagnostics"]
  @impl true
  def reads, do: ["screen"]
  @impl true
  def validate_options(_), do: :ok

  # The option "case" "invalid" gives diagnostics that are not a list.
  @impl true
  def analyze(%{options: %{"case" => "invalid"}} = input) do
    enrichments =
      for e <- input.elements,
          e.type == "screen",
          do: Enrichment.new(e.id, attributes: %{"diagnostics" => %{}})

    {:ok, %Contribution{enrichments: enrichments}}
  end

  def analyze(input) do
    enrichments =
      for e <- input.elements,
          e.type == "screen",
          d <- [
            Ui.diagnostic("unserved_request", "diagnoser", line: 2, detail: "GET /"),
            Ui.diagnostic("malformed_markup", "screens", line: 9)
          ],
          do: Enrichment.new(e.id, attributes: %{"diagnostics" => [d]})

    {:ok, %Contribution{enrichments: enrichments}}
  end
end

defmodule SdmapCore.Test.Nodes do
  @moduledoc false
  # A dataset of a graph database under every artifact the fake analyzer
  # found.
  @behaviour SdmapSdk.Analyzer
  alias SdmapSdk.{Analyzer.Contribution, Element}
  alias SdmapSpec.Contract

  @impl true
  def type, do: "nodes"
  @impl true
  def sdk_version, do: "0.1.0"
  @impl true
  def requires, do: ["fake"]
  @impl true
  def provides, do: ["dataset"]
  @impl true
  def reads, do: ["artifact"]
  @impl true
  def validate_options(_), do: :ok

  @impl true
  def analyze(input) do
    address = Contract.node_address("Movie")

    datasets =
      for e <- input.elements, e.type == "artifact" do
        Element.new("dataset", e.source, Contract.key("neo4j", "app", address),
          name: address,
          parent: e.id,
          attributes: %{
            "contract" => Contract.attribute("data", "neo4j", "app", address),
            "graph" => %{"kind" => "node", "properties" => [%{"name" => "title"}]}
          }
        )
      end

    {:ok, %Contribution{elements: datasets}}
  end
end

defmodule SdmapCore.Test.Reader do
  @moduledoc false
  # A request whose code reads the datasets of the nodes analyzer.
  @behaviour SdmapSdk.Analyzer
  alias SdmapSdk.{Analyzer.Contribution, Element, Link}
  alias SdmapSpec.Contract

  @impl true
  def type, do: "reader"
  @impl true
  def sdk_version, do: "0.1.0"
  @impl true
  def requires, do: ["nodes"]
  @impl true
  def provides, do: ["operation", "function", "exposes:http", "reads:neo4j"]
  @impl true
  def reads, do: ["dataset"]
  @impl true
  def validate_options(_), do: :ok

  @impl true
  def analyze(input) do
    [first | _] = datasets = for e <- input.elements, e.type == "dataset", do: e

    request =
      Element.new("operation", first.source, Contract.key("http", "app", "GET /movies"),
        name: "GET /movies",
        parent: first.parent,
        attributes: %{"contract" => Contract.attribute("call", "http", "app", "GET /movies")}
      )

    code = Element.new("function", first.source, "movies", name: "movies", parent: first.parent)
    read = %{"operations" => [%{"operation" => "read"}]}

    links = [
      Link.new("exposes", code.id, request.id)
      | for(d <- datasets, do: Link.new("reads", code.id, d.id, read))
    ]

    {:ok, %Contribution{elements: [request, code], links: links}}
  end
end

defmodule SdmapCore.Test.MoreNodes do
  @moduledoc false
  # Adds to the graph data of the nodes analyzer; the option "kind" gives
  # the kind it claims.
  @behaviour SdmapSdk.Analyzer
  alias SdmapSdk.{Analyzer.Contribution, Enrichment}

  @impl true
  def type, do: "more_nodes"
  @impl true
  def sdk_version, do: "0.1.0"
  @impl true
  def requires, do: ["nodes"]
  @impl true
  def provides, do: ["dataset.graph"]
  @impl true
  def reads, do: ["dataset"]
  @impl true
  def validate_options(_), do: :ok

  @impl true
  def analyze(input) do
    graph = %{"kind" => input.options["kind"], "properties" => [%{"name" => "released"}]}

    enrichments =
      for e <- input.elements,
          e.type == "dataset",
          do: Enrichment.new(e.id, attributes: %{"graph" => graph})

    {:ok, %Contribution{enrichments: enrichments}}
  end
end

defmodule SdmapCore.Test.Flows do
  @moduledoc false
  # A function under every artifact the fake analyzer found, with a control
  # flow of five nodes and a step of the nodes 1 and 2.
  @behaviour SdmapSdk.Analyzer
  alias SdmapSdk.{Analyzer.Contribution, Element}

  @impl true
  def type, do: "flows"
  @impl true
  def sdk_version, do: "0.1.0"
  @impl true
  def requires, do: ["fake"]
  @impl true
  def provides, do: ["function"]
  @impl true
  def reads, do: ["artifact"]
  @impl true
  def validate_options(_), do: :ok

  @impl true
  def analyze(input) do
    flow = %{
      "nodes" => List.duplicate(%{"kind" => "merge"}, 5),
      "edges" => [],
      "regions" => [],
      "truncated" => false
    }

    step = %{"layer" => "low", "kind" => "mechanics", "nodes" => [1, 2]}

    functions =
      for %Element{type: "artifact"} = e <- input.elements do
        Element.new("function", e.source, "f",
          parent: e.id,
          attributes: %{"control_flow" => flow, "steps" => [step]}
        )
      end

    {:ok, %Contribution{elements: functions}}
  end
end

defmodule SdmapCore.Test.Template do
  @moduledoc false
  # Under an artifact the fake analyzer found a class whose method calls, on its own object,
  # what each of 65 classes below it does in its own way, and a method that calls it on each.
  @behaviour SdmapSdk.Analyzer
  alias SdmapSdk.{Analyzer.Contribution, Element, Link}

  @impl true
  def type, do: "template"
  @impl true
  def sdk_version, do: "0.1.0"
  @impl true
  def requires, do: ["fake"]
  @impl true
  def provides, do: ["function", "unit", "calls", "overrides"]
  @impl true
  def reads, do: ["artifact"]
  @impl true
  def validate_options(_), do: :ok

  @impl true
  def analyze(input) do
    {elements, links} = input.elements |> Enum.find(&(&1.type == "artifact")) |> template()
    {:ok, %Contribution{elements: elements, links: links}}
  end

  defp template(artifact) do
    base = unit(artifact, "Base", %{"access" => ["abstract"]})
    own = function(base, "own", nil)

    run =
      function(base, "run", [dispatched(own, %{"this" => true, "on" => %{"this" => true}})])

    below = for i <- 1..65, do: unit(artifact, "C#{i}", %{"super" => "Base"})
    owns = for c <- below, do: function(c, "own", [])

    callers =
      for c <- below do
        made = %{"kind" => "create", "class" => c.key, "method" => c.key <> "#<init>"}
        on = %{"receiver" => c.key, "on" => %{"node" => 1}}
        function(unit(artifact, "Main", %{}), "main#{c.key}", [made, dispatched(run, on)])
      end

    links =
      for(c <- callers, do: Link.new("calls", c.id, run.id, %{"dispatch" => true})) ++
        for(o <- owns, do: Link.new("overrides", o.id, own.id)) ++
        [Link.new("calls", run.id, own.id, %{"dispatch" => true})]

    units = [base, unit(artifact, "Main", %{}) | below]
    {units ++ [own, run] ++ owns ++ callers, links}
  end

  defp dispatched(to, more),
    do: Map.merge(%{"kind" => "call", "method" => to.key, "dispatch" => true}, more)

  defp unit(artifact, name, more) do
    attributes = Map.put(more, "kind", "class")
    Element.new("unit", artifact.source, name, parent: artifact.id, attributes: attributes)
  end

  defp function(unit, name, nil), do: function(unit, name, %{"access" => ["abstract"]})

  defp function(unit, name, nodes) when is_list(nodes) do
    nodes = [%{"kind" => "initial"} | nodes] ++ [%{"kind" => "final"}]
    edges = for i <- 1..(length(nodes) - 1), do: %{"from" => i - 1, "to" => i}
    flow = %{"nodes" => nodes, "edges" => edges, "regions" => [], "truncated" => false}
    function(unit, name, %{"control_flow" => flow})
  end

  defp function(unit, name, attributes) do
    key = "#{unit.key}##{name}"
    Element.new("function", unit.source, key, name: name, parent: unit.id, attributes: attributes)
  end
end

defmodule SdmapCore.Test.Endless do
  @moduledoc false
  # An endpoint under every artifact the fake analyzer found, whose code
  # calls one method after the other, 2,100 deep; the last one calls a
  # method that two classes implement.
  @behaviour SdmapSdk.Analyzer
  alias SdmapSdk.{Analyzer.Contribution, Element, Link}
  alias SdmapSpec.Contract

  @impl true
  def type, do: "endless"
  @impl true
  def sdk_version, do: "0.1.0"
  @impl true
  def requires, do: ["fake"]
  @impl true
  def provides, do: ["function", "unit", "operation", "calls", "implements", "exposes:http"]
  @impl true
  def reads, do: ["artifact"]
  @impl true
  def validate_options(_), do: :ok

  @impl true
  def analyze(input) do
    parts = for %Element{type: "artifact"} = e <- input.elements, do: endpoint(e)

    {:ok,
     %Contribution{
       elements: Enum.flat_map(parts, &elem(&1, 0)),
       links: Enum.flat_map(parts, &elem(&1, 1))
     }}
  end

  defp endpoint(artifact) do
    [port | ab] = units = for name <- ~w(Port A B), do: unit(artifact, name)
    [run | runs] = for u <- units, do: function(u, "run", if(u == port, do: nil, else: []))

    last = function(port, "last", [%{"method" => run.key, "dispatch" => true}])

    steps =
      Enum.reduce(1..2_100, [last], fn i, [next | _] = all ->
        [function(hd(ab), "step#{i}", [%{"method" => next.key}]) | all]
      end)

    contract = Contract.attribute("call", "http", "app", "GET /long")

    request =
      Element.new("operation", artifact.source, Contract.key("http", "app", "GET /long"),
        name: "GET /long",
        parent: artifact.id,
        attributes: %{"contract" => contract}
      )

    links =
      [Link.new("exposes", hd(steps).id, request.id)] ++
        for([a, b] <- Enum.chunk_every(steps, 2, 1, :discard), do: Link.new("calls", a.id, b.id)) ++
        [Link.new("calls", last.id, run.id, %{"dispatch" => true})] ++
        for(r <- runs, do: Link.new("implements", r.id, run.id))

    {[request, run | units ++ runs ++ steps], links}
  end

  defp unit(artifact, name) do
    kind = if name == "Port", do: %{"kind" => "interface"}, else: %{"interfaces" => ["Port"]}
    Element.new("unit", artifact.source, name, parent: artifact.id, attributes: kind)
  end

  defp function(unit, name, calls) do
    attributes =
      if calls do
        nodes = [%{"kind" => "initial"} | Enum.map(calls, &Map.put(&1, "kind", "call"))]
        flow = %{"nodes" => nodes, "edges" => [], "regions" => [], "truncated" => false}
        %{"control_flow" => flow}
      else
        %{"access" => ["abstract"]}
      end

    Element.new("function", unit.source, "#{unit.key}##{name}()V",
      name: name,
      parent: unit.id,
      attributes: attributes
    )
  end
end

defmodule SdmapCore.Test.Storing do
  @moduledoc false
  # Gives the first call of the endless analyzer once more with `persists`; the
  # option "case" asks for the transaction that begins with it instead, for another change of
  # it too, or for a call that is not there.
  @behaviour SdmapSdk.Analyzer
  alias SdmapSdk.Analyzer.Contribution

  @impl true
  def type, do: "storing"
  @impl true
  def sdk_version, do: "0.1.0"
  @impl true
  def requires, do: ["endless"]
  @impl true
  def provides, do: ["calls.persists", "calls.transaction"]
  @impl true
  def reads, do: ["calls"]
  @impl true
  def validate_options(_), do: :ok

  @impl true
  def analyze(input) do
    call = Enum.find(input.links, &(&1.type == "calls"))
    marked = put_in(call.attributes["persists"], "possible")

    link =
      case input.options["case"] do
        "begun" -> put_in(call.attributes["transaction"], %{})
        "changed" -> put_in(marked.attributes["order"], 7)
        "new" -> %{marked | from: call.to, to: call.from}
        _ -> marked
      end

    {:ok, %Contribution{links: [link]}}
  end
end

defmodule SdmapCore.Test.MoreSteps do
  @moduledoc false
  # Adds a step of the nodes that the option "nodes" gives to the functions
  # of the flows analyzer.
  @behaviour SdmapSdk.Analyzer
  alias SdmapSdk.{Analyzer.Contribution, Enrichment}

  @impl true
  def type, do: "more_steps"
  @impl true
  def sdk_version, do: "0.1.0"
  @impl true
  def requires, do: ["flows"]
  @impl true
  def provides, do: ["function.steps"]
  @impl true
  def reads, do: ["function"]
  @impl true
  def validate_options(_), do: :ok

  @impl true
  def analyze(input) do
    step = %{"layer" => "high", "kind" => "mechanics", "nodes" => input.options["nodes"]}

    enrichments =
      for e <- input.elements,
          e.type == "function",
          do: Enrichment.new(e.id, attributes: %{"steps" => [step]})

    {:ok, %Contribution{enrichments: enrichments}}
  end
end

defmodule SdmapCore.Test.Output do
  @moduledoc false
  @behaviour SdmapSdk.Output

  @impl true
  def type, do: "lines"
  @impl true
  def sdk_version, do: "0.1.0"
  @impl true
  def validate_options(_), do: :ok

  @impl true
  def render(input, options) do
    lines =
      for e <- input.elements, do: "#{e.type} #{e.key}\n"

    links = for l <- input.links, do: "#{l.type} #{l.from} #{l.to}\n"
    sources = for s <- input.sources, do: "#{s.id} #{s.mode} #{s.snapshot}\n"

    views =
      for v <- input.views,
          do: "#{v.name} #{Enum.join(v.layers, ",")} #{Enum.join(v.abstractions, ",")}\n"

    files = [
      {"elements.txt", lines},
      {"sub/links.txt", links},
      {"sources.txt", sources},
      {"views.txt", views}
    ]

    files = if path = options["extra"], do: [{path, "x"} | files], else: files
    {:ok, files}
  end
end

defmodule SdmapCore.Test.Auto do
  @moduledoc false
  @behaviour SdmapSdk.Analyzer
  alias SdmapSdk.{Analyzer.Contribution, Enrichment}

  @impl true
  def type, do: "auto"
  @impl true
  def sdk_version, do: "0.1.0"
  @impl true
  def requires, do: ["fake"]
  @impl true
  def provides, do: ["unit.auto"]
  @impl true
  def reads, do: ["unit"]
  @impl true
  def validate_options(_), do: :ok

  # Applies to classes of the package x, which the fake analyzer finds in
  # source b.
  @impl true
  def applies?(input), do: Enum.any?(input.elements, &String.starts_with?(&1.key, "x."))

  @impl true
  def analyze(input) do
    enrichments =
      for e <- input.elements,
          e.type == "unit",
          do: Enrichment.new(e.id, attributes: %{"auto" => true})

    {:ok, %Contribution{enrichments: enrichments}}
  end
end

defmodule SdmapCore.Test.Afterward do
  @moduledoc false
  @behaviour SdmapSdk.Analyzer
  alias SdmapSdk.{Analyzer.Contribution, Enrichment}

  @impl true
  def type, do: "afterward"
  @impl true
  def sdk_version, do: "0.1.0"
  @impl true
  def requires, do: ["fake"]
  @impl true
  def provides, do: ["unit.saw_auto"]
  @impl true
  # Before `auto` by type, but reads what it adds, so runs after it if it
  # runs.
  def reads, do: ["unit", "unit.auto"]
  @impl true
  def validate_options(_), do: :ok

  @impl true
  def applies?(input), do: Enum.any?(input.elements, &String.starts_with?(&1.key, "x."))

  # Records whether `auto` ran before.
  @impl true
  def analyze(input) do
    enrichments =
      for e <- input.elements,
          e.type == "unit",
          do: Enrichment.new(e.id, attributes: %{"saw_auto" => e.attributes["auto"] == true})

    {:ok, %Contribution{enrichments: enrichments}}
  end
end

defmodule SdmapCore.Test.Pairs do
  @moduledoc false
  @behaviour SdmapSdk.Inferencer
  alias SdmapSdk.{Inference, Inferencer.Result}

  @impl true
  def type, do: "pairs"
  @impl true
  def sdk_version, do: "0.1.0"
  @impl true
  def validate_options(%{"value" => v}) when is_integer(v), do: :ok
  def validate_options(options) when map_size(options) == 0, do: :ok
  def validate_options(_), do: {:error, [{"/value", "must be an integer"}]}

  # Every two classes are alike, with the configured value; all classes
  # form one family.
  @impl true
  def infer(input) do
    value = Map.get(input.options, "value", 50)
    classes = for e <- input.elements, e.type == "unit", do: e.id

    pairs =
      for a <- classes, b <- classes, a < b do
        Inference.new("similar", [a, b], value, "pairs", "fake 1", %{"note" => "test"})
      end

    {:ok,
     %Result{
       inferences: [Inference.new("family", classes, value, "pairs", "fake 1") | pairs],
       diagnostics: [SdmapSdk.Diagnostic.warning(:note, "estimated")]
     }}
  end
end

defmodule SdmapCore.Test.Summary do
  @moduledoc false
  @behaviour SdmapSdk.Inferencer
  alias SdmapSdk.{Inference, Inferencer.Result}

  @impl true
  def type, do: "summary"
  @impl true
  def sdk_version, do: "0.1.0"
  @impl true
  def validate_options(_), do: :ok

  # One family of all elements, valued by the number of earlier estimates.
  @impl true
  def infer(input) do
    ids = Enum.map(input.elements, & &1.id)
    value = min(length(input.inferences), 100)
    {:ok, %Result{inferences: [Inference.new("family", ids, value, "summary", "fake 1")]}}
  end
end

defmodule SdmapCore.Test.Broken do
  @moduledoc false
  @behaviour SdmapSdk.Inferencer
  alias SdmapSdk.{Inference, Inferencer.Result}

  @impl true
  def type, do: "broken"
  @impl true
  def sdk_version, do: "0.1.0"
  @impl true
  def validate_options(_), do: :ok

  # Fails the way the option `how` says.
  @impl true
  def infer(input) do
    [a, b | _] = input.elements |> Enum.map(& &1.id) |> Enum.sort()
    ok = Inference.new("similar", [a, b], 50, "broken", "fake 1")

    case input.options["how"] do
      "crash" ->
        raise "boom"

      "error" ->
        {:error, SdmapSdk.Diagnostic.error(:no_model, "no model")}

      "unknown_element" ->
        {:ok, %Result{inferences: [%{ok | elements: [a, String.duplicate("0", 64)]}]}}

      "wrong_id" ->
        {:ok, %Result{inferences: [%{ok | value: 51, method: "other"}]}}

      "value" ->
        {:ok, %Result{inferences: [%{ok | value: 0.5}]}}

      "twice" ->
        {:ok, %Result{inferences: [ok, ok]}}

      "match_three" ->
        {:ok,
         %Result{
           inferences: [
             Inference.new(
               "match",
               Enum.take(Enum.map(input.elements, & &1.id), 3),
               50,
               "broken",
               "fake 1"
             )
           ]
         }}

      "three" ->
        {:ok,
         %Result{
           inferences: [
             Inference.new(
               "similar",
               Enum.take(Enum.map(input.elements, & &1.id), 3),
               50,
               "broken",
               "fake 1"
             )
           ]
         }}
    end
  end
end

defmodule SdmapCore.Test.Files do
  @moduledoc false
  @behaviour SdmapSdk.Analyzer
  alias SdmapSdk.{Analyzer.Contribution, Element}

  @impl true
  def type, do: "files"
  @impl true
  def sdk_version, do: "0.1.0"
  @impl true
  def requires, do: []
  @impl true
  def provides, do: ["dataset", "trigger"]
  @impl true
  def reads, do: []
  @impl true
  def validate_options(_), do: :ok

  # Per source, a folder that the source writes and one whose files start
  # it, mounted under different paths.
  @impl true
  def analyze(input) do
    elements =
      for s <- input.sources,
          {type, concept, folder} <- [
            {"dataset", "data", "/out/#{s.id}/orders/"},
            {"trigger", "trigger", "/in/orders/"}
          ] do
        Element.new(type, s.id, SdmapSpec.Contract.key("file", nil, folder),
          name: folder,
          layers: [],
          attributes: %{
            "contract" => SdmapSpec.Contract.attribute(concept, "file", nil, folder),
            "file" => %{"path" => folder, "patterns" => ["{}.csv"]}
          }
        )
      end

    {:ok, %Contribution{elements: elements}}
  end
end

defmodule SdmapCore.Test.Hosting do
  @moduledoc false
  # Hosts dialects, as the `html` analyzer does: records on each class the
  # dialects it got, with their options. Runs only if listed.
  @behaviour SdmapSdk.Analyzer
  alias SdmapSdk.{Analyzer.Contribution, Enrichment}

  @impl true
  def type, do: "hosting"
  @impl true
  def sdk_version, do: "0.1.0"
  @impl true
  def requires, do: ["fake"]
  @impl true
  def provides, do: ["unit.analyzers", "unit.dialects"]
  @impl true
  def reads, do: ["unit"]
  @impl true
  def validate_options(_), do: :ok

  @impl true
  def analyze(input) do
    got = for {m, options} <- input.dialects, do: %{"type" => m.type(), "options" => options}

    enrichments =
      for e <- input.elements,
          e.type == "unit",
          do:
            Enrichment.new(e.id,
              attributes: %{"dialects" => got, "analyzers" => input.analyzers}
            )

    {:ok, %Contribution{enrichments: enrichments}}
  end
end

defmodule SdmapCore.Test.Dialect do
  @moduledoc false
  @behaviour SdmapSdk.Dialect

  @impl true
  def type, do: "zeta"
  @impl true
  def sdk_version, do: "0.1.0"
  @impl true
  def language, do: "fake"
  @impl true
  def prefixes, do: ["z-"]

  @impl true
  def validate_options(options) do
    if Map.has_key?(options, "bad"), do: {:error, [{"/bad", "is not an option"}]}, else: :ok
  end

  @impl true
  def analyze(_document, _context), do: {:ok, %SdmapSdk.Dialect.Result{}}
end

defmodule SdmapCore.Test.OtherDialect do
  @moduledoc false
  @behaviour SdmapSdk.Dialect

  @impl true
  def type, do: "alpha"
  @impl true
  def sdk_version, do: "0.1.0"
  @impl true
  def language, do: "fake"
  @impl true
  def prefixes, do: []
  @impl true
  def validate_options(_), do: :ok
  @impl true
  def analyze(_document, _context), do: {:ok, %SdmapSdk.Dialect.Result{}}
end

for {module, type, holds, stored_as} <- [
      {SdmapCore.Test.Boxes, "boxes", %{"a.Box" => "one"}, "embedded"},
      {SdmapCore.Test.MoreBoxes, "more_boxes", %{"a.Box" => "many", "a.List" => "many"}, "entity"}
    ] do
  defmodule module do
    @moduledoc false
    # Says what generic types hold and what it is stored as, for each artifact.
    @behaviour SdmapSdk.Analyzer
    alias SdmapSdk.{Analyzer.Contribution, Enrichment}

    @type_name type
    @stored_as stored_as
    @containers Map.new(holds, fn {name, holds} -> {name, %{"holds" => holds}} end)

    @impl true
    def type, do: @type_name
    @impl true
    def sdk_version, do: "0.1.0"
    @impl true
    def requires, do: ["fake"]
    @impl true
    def provides, do: ["artifact.containers", "artifact.stored_as"]
    @impl true
    def reads, do: ["artifact"]
    @impl true
    def validate_options(_), do: :ok

    @impl true
    def analyze(input) do
      enrichments =
        for %{type: "artifact"} = e <- input.elements,
            do:
              Enrichment.new(e.id,
                attributes: %{"containers" => @containers, "stored_as" => @stored_as}
              )

      {:ok, %Contribution{enrichments: enrichments}}
    end
  end
end

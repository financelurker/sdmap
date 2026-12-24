# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

# The language Quill, its framework Quillworks, the database Burrow and the
# protocol Pigeon do not exist: no output can know them.
defmodule SdmapCliNewLanguageTest.Connector do
  @moduledoc false
  @behaviour SdmapSdk.Connector

  @impl true
  def type, do: "quill"
  @impl true
  def sdk_version, do: "0.1.0"
  @impl true
  def validate_options(_), do: :ok

  @impl true
  def acquire(_source),
    do: {:ok, [%SdmapSdk.Item{key: "a", content: {:binary, ""}, origin: "test", revision: "1"}]}
end

defmodule SdmapCliNewLanguageTest.Analyzer do
  @moduledoc false
  @behaviour SdmapSdk.Analyzer

  alias SdmapSdk.{Analyzer.Contribution, Element, Link}
  alias SdmapSpec.Contract

  @impl true
  def type, do: "quill"
  @impl true
  def sdk_version, do: "0.1.0"
  @impl true
  def validate_options(_), do: :ok
  @impl true
  def requires, do: []
  @impl true
  def reads, do: []
  @impl true
  def provides,
    do: ~w(artifact namespace unit function component library dataset operation data_type
           calls reads writes exposes represents depends_on carries)

  @impl true
  def applies?(_input), do: true

  @impl true
  def analyze(_input) do
    artifact = element("artifact", "shop", nil)
    package = element("namespace", "shop", artifact)
    orders = element("unit", "shop.Orders", package, name: "Orders", kind: "class")
    line = element("unit", "shop.Line", package, name: "Line", kind: "class")

    # Code that the language's compiler writes, and a constructor.
    make = function(line, "~make", %{"kind" => "constructor"}, "Line")
    body = function(orders, "~block 1", %{"access" => ["synthetic"]})
    save = function(orders, "save", %{})

    place =
      function(orders, "place", %{
        "control_flow" =>
          flow([
            %{"kind" => "call", "method" => make.key, "constructor" => true, "line" => 2},
            %{"kind" => "call", "method" => body.key, "lambda" => true, "line" => 3},
            %{"kind" => "call", "method" => save.key, "lambda" => true, "text" => "save^"},
            %{
              "kind" => "call",
              "method" => "quill.List#each",
              "from" => [%{"node" => 3}],
              "standard_library" => true,
              "line" => 4
            },
            %{"kind" => "return", "value" => %{"node" => 1}, "text" => "<line>"}
          ])
      })

    keeper =
      element("component", "shop.Orders", artifact,
        name: "Orders",
        framework: "quillworks",
        stereotypes: ["keeper"],
        shown_in: "Quillworks"
      )

    base = element("library", "quill-base", artifact, shown_in: "Quill base")
    order = element("data_type", "pigeon Order", artifact, name: "Order", shown_in: "Letters")

    operation =
      element("operation", "pigeon shop.v1.Orders/Place", artifact,
        name: "shop.v1.Orders/Place",
        contract: Contract.attribute("call", "pigeon", nil, "shop.v1.Orders/Place"),
        short_name: "Orders/Place",
        shown_in: "Pigeon post"
      )

    table =
      element("dataset", "burrow orders", artifact,
        name: "orders",
        contract: Contract.attribute("data", "burrow", nil, "orders"),
        shape: "table",
        burrow: %{"columns" => [%{"name" => "total", "type" => "coin"}], "primary_key" => ["id"]}
      )

    notes =
      element("dataset", "burrow notes", artifact,
        name: "notes",
        contract: Contract.attribute("data", "burrow", nil, "notes")
      )

    {:ok,
     %Contribution{
       elements:
         [artifact, package, orders, line, make, body, save, place, keeper, base, order] ++
           [operation, table, notes],
       links: [
         Link.new("represents", keeper.id, orders.id),
         Link.new("depends_on", artifact.id, base.id),
         Link.new("exposes", place.id, operation.id),
         Link.new("carries", operation.id, order.id, %{"role" => "request"}),
         Link.new("calls", place.id, make.id, %{"order" => 0}),
         Link.new("calls", place.id, body.id, %{"order" => 1}),
         Link.new("calls", place.id, save.id, %{"order" => 2}),
         Link.new("writes", save.id, table.id),
         Link.new("reads", body.id, notes.id)
       ]
     }}
  end

  defp function(unit, member, attributes, name \\ nil) do
    Element.new("function", "app", unit.key <> "#" <> member,
      name: name || member,
      parent: unit.id,
      layers: ["quill"],
      attributes: Map.merge(%{"kind" => "method", "access" => ["public"]}, attributes)
    )
  end

  defp element(type, key, parent, opts \\ []) do
    {name, attributes} = Keyword.pop(opts, :name, key)

    Element.new(type, "app", key,
      name: name,
      parent: parent && parent.id,
      layers: ["quill"],
      attributes: Map.new(attributes, fn {k, v} -> {Atom.to_string(k), v} end)
    )
  end

  defp flow(steps) do
    nodes = [%{"kind" => "initial"} | steps] ++ [%{"kind" => "final"}]

    %{
      "nodes" => nodes,
      "edges" => for(i <- 1..(length(nodes) - 1), do: %{"from" => i - 1, "to" => i}),
      "regions" => [],
      "truncated" => false
    }
  end
end

defmodule SdmapCliNewLanguageTest do
  use ExUnit.Case, async: false

  import ExUnit.CaptureIO

  alias SdmapCliNewLanguageTest.{Analyzer, Connector}

  @plugins [Connector, Analyzer, SdmapWebmap, SdmapMermaid, SdmapJson]

  # What an output may only say if an analyzer did.
  @known ~w(java jvm elixir erlang otp beam spring grpc http sql neo4j maven bean <init> lambda$)

  setup_all do
    dir = Path.join(System.tmp_dir!(), "sdmap-quill-#{System.unique_integer([:positive])}")
    File.mkdir_p!(dir)
    on_exit(fn -> File.rm_rf!(dir) end)
    path = Path.join(dir, "sdmap.json")

    File.write!(
      path,
      JSON.encode!(%{
        "config_version" => "0.1.0",
        "name" => "Shop",
        "snapshot" => "snapshot",
        "sources" => [%{"id" => "app", "type" => "quill", "mode" => "refreshed"}],
        "outputs" =>
          for(
            {t, p} <- [webmap: "map", mermaid: "mermaid", json: "json"],
            do: %{"type" => t, "path" => p}
          )
      })
    )

    ExUnit.CaptureLog.capture_log(fn ->
      {:ok, _} = SdmapCore.acquire(path, @plugins)
      project = &SdmapCli.View.project_with_shadows/3
      {:ok, %{diagnostics: []}} = SdmapCore.build(path, @plugins, project: project)
    end)

    %{dir: dir, config: path}
  end

  defp texts(dir, pattern),
    do: dir |> Path.join(pattern) |> Path.wildcard() |> Enum.map_join("\n", &File.read!/1)

  defp query(config, args) do
    {:ok, query} = SdmapCli.Query.check([config: config], args)
    capture_io(fn -> assert SdmapCli.Query.run(query, @plugins, fn _ -> :ok end) == 0 end)
  end

  defp assert_neutral(text) do
    for word <- @known,
        do: refute(text =~ ~r/(?<![\p{L}\d_])#{Regex.escape(word)}(?![\p{L}\d_])/iu, word)
  end

  test "the web map draws a language and a database that it does not know", %{dir: dir} do
    map = texts(dir, "map/uml/**/*.js")

    # The table with its column, and what is stored in no table.
    assert map =~ "«table»"
    assert map =~ "total: coin"
    assert map =~ "«dataset»"
    assert map =~ ~s(["notes","burrow","records")
    # The names that the analyzer gives groups and operations.
    for name <- ["Pigeon post", "Letters", "Quill base", "Quillworks", "Orders/Place"],
        do: assert(map =~ name, name)

    # The activity: a new object, a lambda without its key, a reference and
    # a returned value as the language writes them.
    assert map =~ "new Line()"
    assert map =~ ~s(["lambda",3,)
    assert map =~ "List.each(save^)"
    assert map =~ ~s(["return",null,"<line>",)
    # `bean` is the name of a drawn part in the data of the page.
    map |> String.replace(~s("bean":), "") |> assert_neutral()
  end

  test "Mermaid diagrams draw them", %{dir: dir} do
    text = texts(dir, "mermaid/**/*.{md,mmd}")

    for name <- ["«table»<br/>orders", "«dataset»<br/>notes", "Pigeon post", "Orders/Place"],
        do: assert(text =~ name, name)

    assert text =~ "<<keeper>>"
    assert_neutral(text)
  end

  test "the CLI answers questions about them", %{config: config} do
    impact = query(config, ["impact", "component:shop.Orders"])
    assert impact =~ "«keeper» Orders"
    assert impact =~ "«pigeon» Orders/Place"
    assert impact =~ "«burrow» orders"

    entries = query(config, ["entries"])
    assert entries =~ "Orders/Place"
    assert_neutral(impact <> entries)

    {0, sequence, _} =
      SdmapCli.Diagram.run(
        "sequence",
        "shop.v1.Orders/Place",
        [config: config],
        @plugins
      )

    assert sequence =~ "p0->>p1: shop.v1.Orders/Place"
    assert sequence =~ "orders #40;burrow#41;"
    assert_neutral(sequence)
  end
end

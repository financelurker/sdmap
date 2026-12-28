# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapCliNamesTest.Connector do
  @moduledoc false
  @behaviour SdmapSdk.Connector

  @impl true
  def type, do: "names"
  @impl true
  def sdk_version, do: "0.1.0"
  @impl true
  def validate_options(_), do: :ok

  @impl true
  def acquire(_source),
    do: {:ok, [%SdmapSdk.Item{key: "a", content: {:binary, ""}, origin: "test", revision: "1"}]}
end

defmodule SdmapCliNamesTest.Analyzer do
  @moduledoc false
  @behaviour SdmapSdk.Analyzer

  alias SdmapSdk.{Analyzer.Contribution, Element, Link}

  @impl true
  def type, do: "names"
  @impl true
  def sdk_version, do: "0.1.0"
  @impl true
  def validate_options(_), do: :ok
  @impl true
  def requires, do: []
  @impl true
  def reads, do: []
  @impl true
  def provides, do: ~w(artifact unit function dataset calls writes)
  @impl true
  def applies?(_input), do: true

  # shop.Shop.run() calls save() of the classes a.Order, b.Order and
  # a.Cart, each of which writes a table of its own. Nothing links to
  # the table "alone".
  @impl true
  def analyze(_input) do
    source = "app"
    artifact = Element.new("artifact", source, "shop", name: "shop")
    class = &Element.new("unit", source, &1, name: &2, parent: artifact.id)

    table = fn name ->
      contract = SdmapSpec.Contract.attribute("data", "sql", nil, name)

      Element.new("dataset", source, "sql " <> name,
        name: name,
        attributes: %{"contract" => contract}
      )
    end

    [shop | saving] =
      classes = [
        class.("shop.Shop", "Shop"),
        class.("a.Order", "Order"),
        class.("b.Order", "Order"),
        class.("a.Cart", "Cart")
      ]

    saves = for {c, i} <- Enum.with_index(saving, 1), do: method(c, "save", [], i)
    run = method(shop, "run", for(s <- saves, do: %{"kind" => "call", "method" => s.key}), 1)
    tables = for n <- ~w(one two three), do: table.(n)

    links =
      for {s, t} <- Enum.zip(saves, tables),
          l <- [Link.new("calls", run.id, s.id), Link.new("writes", s.id, t.id)],
          do: l

    {:ok,
     %Contribution{
       elements: [artifact, run, table.("alone")] ++ classes ++ saves ++ tables,
       links: links
     }}
  end

  defp method(class, name, calls, line) do
    nodes = [%{"kind" => "initial"}] ++ calls ++ [%{"kind" => "return"}, %{"kind" => "final"}]

    Element.new("function", class.source, "#{class.key}##{name}()",
      name: name <> "()",
      parent: class.id,
      attributes: %{
        "kind" => "method",
        "line" => line,
        "control_flow" => %{
          "nodes" => nodes,
          "edges" => for(i <- 0..(length(nodes) - 2), do: %{"from" => i, "to" => i + 1}),
          "regions" => [],
          "truncated" => false
        }
      }
    )
  end
end

defmodule SdmapCliNamesTest do
  use ExUnit.Case, async: true

  @moduletag :tmp_dir
  @plugins [SdmapCliNamesTest.Connector, SdmapCliNamesTest.Analyzer, SdmapJson]

  setup %{tmp_dir: dir} do
    path = Path.join(dir, "sdmap.json")

    File.write!(
      path,
      JSON.encode!(%{
        "config_version" => "0.1.0",
        "name" => "Shop",
        "snapshot" => "snapshot",
        "sources" => [%{"id" => "app", "type" => "names", "mode" => "refreshed"}],
        "outputs" => [%{"type" => "json", "path" => "json"}]
      })
    )

    {:ok, _} = SdmapCore.acquire(path, @plugins)
    {:ok, %{diagnostics: []}} = SdmapCore.build(path, @plugins)

    ask = fn args, opts ->
      # The same with and without the index.
      [answer, answer] =
        for more <- [[], [no_cache: true]] do
          {:ok, query} = SdmapCli.Query.check([config: path, view: "code"] ++ opts ++ more, args)
          {0, out, err} = SdmapCli.Query.execute(query, SdmapCli.Query.direct(@plugins))
          {IO.iodata_to_binary(out), IO.iodata_to_binary(err)}
        end

      answer
    end

    %{ask: ask}
  end

  test "impact and path name the package where the class does not suffice", %{ask: ask} do
    {impact, ""} = ask.(["impact", "shop.Shop#run()"], details: true)
    assert impact =~ "- «method» Shop.run\n"

    assert for([_, via] <- Regex.scan(~r/via (".*")/, impact), do: via) ==
             [~s("a.Order.save"), ~s("b.Order.save"), ~s("Cart.save")]

    # The same method has the same name in every answer.
    {alone, ""} = ask.(["impact", "a.Order#save()"], details: true)
    assert alone =~ "- «method» a.Order.save\n"

    {path, ""} = ask.(["path", "shop.Shop#run()", "sql two"], [])
    assert path =~ "writes sql one\tvia a.Order.save\n"
    assert path =~ "writes sql two\tvia b.Order.save\t"

    {path, ""} = ask.(["path", "a.Order#save()", "sql one"], [])
    assert path =~ "path\ta.Order.save → sql one\n"
  end

  test "links says how many go the other way when there are none", %{ask: ask} do
    assert ask.(["links", "sql one"], []) ==
             {"", "note: no links out; --direction in has 1 [no_links]\n"}

    assert ask.(["links", "shop.Shop#run()"], direction: "in") ==
             {"", "note: no links in; --direction out has 3 [no_links]\n"}

    assert ask.(["links", "sql alone"], []) == {"", "note: no links in or out [no_links]\n"}
    assert ask.(["links", "sql alone"], direction: "both") == {"", ""}

    assert {"1  out  writes" <> _, ""} = ask.(["links", "a.Order#save()"], [])
    {json, "note:" <> _} = ask.(["links", "sql one"], format: "json")
    assert JSON.decode!(json)["results"] == []
  end
end

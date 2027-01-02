# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapBeamAnalyzer.DeclaredTest do
  use ExUnit.Case, async: true

  import SdmapBeamAnalyzer.TestHelper

  alias SdmapBeamAnalyzer.Analyzer

  doctest SdmapBeamAnalyzer.Declared

  @added ~w(parameter_names parameters returns documentation deprecated)
  @shop """
  defmodule Shop do
    @moduledoc "The shop."
    @enforce_keys [:id]
    @type t :: %__MODULE__{id: integer(), name: String.t() | nil}
    defstruct [:id, :name]

    @doc "Places an order."
    @deprecated "Use buy/2"
    @spec place(order :: t(), keyword()) :: {:ok, t()} | :error
    def place(%{id: id} = order, opts) when id > 1, do: {:ok, {order, opts}}
    def place(_, _), do: :error

    @doc "Doubles it."
    defmacro twice(x), do: {x, x}
    defp hidden(%{}), do: 1
    def shown, do: hidden(%{})
  end

  defmodule Shop.Sender do
    @doc "Sends it."
    @callback send(Shop.t()) :: :ok
  end
  """

  # The release and its source code, with a module compiled from `text`.
  defp analyze(text, code) do
    beams =
      for {module, binary} <- Code.compile_string(text, "lib/shop.ex"), into: %{} do
        :code.purge(module)
        :code.delete(module)
        {"lib/greeter-0.1.0/ebin/#{module}.beam", binary}
      end

    {:ok, c} = Analyzer.analyze(input(Map.merge(files(release()), beams), code))
    c
  end

  defp attributes(c, key),
    do: Enum.find(c.elements, &(&1.key == key and &1.type in ["unit", "function"])).attributes

  # The module is in no `.app` file, which does not matter here.
  defp codes(c),
    do: Enum.sort(for d <- c.diagnostics, d.code != :unlisted_module, do: d.code)

  defp message(c, code), do: Enum.find(c.diagnostics, &(&1.code == code)).message

  setup_all do
    %{shop: analyze(@shop, Map.put(code(), "greeter/lib/shop.ex", @shop))}
  end

  test "source code adds attributes only, and names to the control flow" do
    {:ok, without} = Analyzer.analyze(input())
    {:ok, with_code} = Analyzer.analyze(input(files(release()), code()))

    plain = fn c ->
      for e <- c.elements,
          do: %{e | attributes: Map.drop(e.attributes, @added ++ ["control_flow"])}
    end

    assert plain.(with_code) == plain.(without)
    assert with_code.links == without.links
    assert codes(without) == [:no_source_code]
    assert codes(with_code) == []

    nodes = fn c ->
      for e <- c.elements,
          node <- get_in(e.attributes, ["control_flow", "nodes"]) || [],
          do: {e.key, node["kind"], node["line"], node["method"]}
    end

    assert nodes.(with_code) == nodes.(without)
  end

  test "functions, macros and callbacks have names, types and descriptions", %{shop: c} do
    assert %{
             "parameter_names" => ["order", "opts"],
             "parameters" => ["t()", "keyword()"],
             "returns" => "{:ok, t()} | :error",
             "documentation" => "Places an order.",
             "deprecated" => "Use buy/2"
           } = place = attributes(c, "Shop#place/2")

    [decision | _] = for %{"kind" => "decision"} = n <- place["control_flow"]["nodes"], do: n
    assert inspect(decision) =~ "order"
    refute inspect(place["control_flow"]) =~ "arg1"

    assert %{"parameter_names" => ["_"], "documentation" => "Sends it."} =
             attributes(c, "Shop.Sender#send/1")

    assert attributes(c, "Shop")["documentation"] == "The shop."
    assert %{"parameter_names" => ["x"], "kind" => "macro"} = attributes(c, "Shop#twice/1")
    assert %{"parameter_names" => ["_"]} = attributes(c, "Shop#hidden/1")
    refute is_map_key(attributes(c, "Shop#__struct__/0"), "parameter_names")
  end

  test "fields have types, and which are required", %{shop: c} do
    assert attributes(c, "Shop")["fields"] == [
             %{
               "name" => "id",
               "access" => ["public"],
               "type" => "integer()",
               "required" => true
             },
             %{"name" => "name", "access" => ["public"], "type" => "String.t() | nil"}
           ]
  end

  test "a record that is a tuple comes from the source code" do
    records = "-record(state, {count = 0 :: integer(), name}).\n"
    key = "counter/src/counter_server.erl"
    # On the last line, so that the functions stay where they are.
    code = Map.update!(code(), key, &(&1 <> records))
    {:ok, c} = Analyzer.analyze(input(files(release()), code))

    assert attributes(c, "counter_server")["records"] == [
             %{
               "name" => "state",
               "tuple" => true,
               "fields" => [%{"name" => "count", "type" => "integer()"}, %{"name" => "name"}]
             }
           ]

    assert codes(c) == []
  end

  test "warns where the source code is not that of the release" do
    changed =
      @shop
      |> String.replace("  defmacro", "\n  def added(x), do: x\n  defmacro")
      |> String.replace("def shown,", "def renamed,")

    c = analyze(@shop, Map.put(code(), "greeter/lib/shop.ex", changed))

    assert [
             :not_in_release,
             :not_in_source_code,
             :source_code_moved
           ] = codes(c)

    assert message(c, :not_in_release) ==
             "2 functions of the source code are not in the release, the first is Shop#added/1 " <>
               "(line 15 in the source code): is the source code that of this release?"

    assert message(c, :not_in_source_code) =~
             "1 functions of the release are not in its source code, the first is Shop#shown/0 " <>
               "(line 16 in the release)"

    assert message(c, :source_code_moved) =~
             "2 functions are at another line in the source code than in the release, the first " <>
               "is Shop#twice/1 (line 16 in the source code, 14 in the release)"

    # What fits is there nevertheless.
    assert attributes(c, "Shop#twice/1")["parameter_names"] == ["x"]
  end

  test "warns of a module that the source code of its application lacks" do
    c = analyze(@shop, code())
    assert codes(c) == [:module_not_in_source_code]

    assert message(c, :module_not_in_source_code) ==
             "2 modules of applications with source code are not in it, such as Shop.Sender"

    # An application without any, such as a dependency, is no difference.
    {:ok, c} =
      Analyzer.analyze(
        input(files(release()), Map.delete(code(), "counter/src/counter_server.erl"))
      )

    assert codes(c) == []
  end

  test "of several files with a module the one counts that the release names" do
    other = "defmodule Shop do\n  def place(wrong, file), do: {wrong, file}\nend"

    c =
      analyze(
        @shop,
        Map.merge(code(), %{
          "greeter/lib/shop.ex" => @shop,
          "greeter/test/support/shop.ex" => other
        })
      )

    assert attributes(c, "Shop#place/2")["parameter_names"] == ["order", "opts"]
  end

  test "reports source code that cannot be read, and maps the release" do
    code =
      Map.merge(code(), %{
        "a.ex" => "defmodule A do",
        "b.erl" => "-module(b).\n-spec f() -> ?A(x) y.\n-spec g() -> ?A(x) y.\n",
        "c.ex" => <<255>>
      })

    {:ok, c} = Analyzer.analyze(input(files(release()), code))

    assert [
             {"a.ex", "the file cannot be parsed from line " <> _},
             {"b.erl", "2 declarations cannot be read, the first at line 2"},
             {"c.ex", "the file is not in UTF-8"}
           ] = Enum.sort(for d <- c.diagnostics, do: {d.location["item"], d.message})

    assert attributes(c, "Greeter.Hello#greet/1")["parameter_names"] == ["name"]
  end
end

# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: Apache-2.0

defmodule SdmapSpec.PatternTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias SdmapSpec.Pattern

  doctest Pattern

  describe "file_path/1" do
    test "keeps a plain path" do
      assert Pattern.file_path("/etc/shop/extra.yml") == "/etc/shop/extra.yml"
      assert Pattern.file_path("orders/today.csv") == "orders/today.csv"
    end

    test "marks folders with a trailing slash" do
      assert Pattern.file_path("/out/orders/") == "/out/orders/"
      assert Pattern.file_path("/") == "/"
    end

    test "keeps .. and placeholders, also with slashes inside" do
      assert Pattern.file_path("../shared/${base.dir:/tmp/x}/{}.csv") ==
               "../shared/${base.dir:/tmp/x}/{}.csv"
    end

    test "turns ** within other text into *" do
      assert Pattern.file_path("/a/x**y/b") == "/a/x*y/b"
    end

    test "merges adjacent variables and adjacent stars, but keeps where they come from" do
      assert Pattern.file_path("/a/{x}{y}**?.csv") == "/a/{}*?.csv"
    end
  end

  describe "overlap/3 for kafka" do
    test "a pattern meets the topics it stands for, and other patterns" do
      assert Pattern.overlap("kafka", "orders.?*", "orders.eu") == :pattern
      assert Pattern.overlap("kafka", "orders.?*", "orders.") == nil
      assert Pattern.overlap("kafka", "orders*", "returns") == nil
      assert Pattern.overlap("kafka", "*.eu", "orders.*") == :pattern
      assert Pattern.overlap("kafka", "orders*", "orders-{}") == :pattern
    end

    test "a topic that is not known meets none" do
      assert Pattern.overlap("kafka", "*", "${topics.orders}") == nil
    end
  end

  describe "overlap/3 for file" do
    test "a concrete path meets a pattern" do
      assert Pattern.overlap("file", "/out/orders/2026-12-17.csv", "/out/orders/{}.csv") ==
               :pattern
    end

    test "** stands for no segment as well" do
      assert Pattern.overlap("file", "/data/**/orders/{}", "/data/orders/x") == :pattern
    end

    test "a code value has at least one character, a glob star may be empty" do
      assert Pattern.overlap("file", "/out/{}.csv", "/out/.csv") == nil
      assert Pattern.overlap("file", "/out/*.csv", "/out/.csv") == :pattern
      assert Pattern.overlap("file", "/out/{}.csv", "/out/*.csv") == :pattern
      assert Pattern.overlap("file", "/out/?.csv", "/out/ab.csv") == nil
      assert Pattern.overlap("file", "/out/??.csv", "/out/{}b.csv") == :pattern
    end

    test "different extensions do not meet" do
      assert Pattern.overlap("file", "/out/{}.csv", "/out/{}.xml") == nil
    end

    test "an absolute and a relative path meet only by suffix" do
      assert Pattern.overlap("file", "/data/orders/{}.csv", "orders/{}.csv") == :suffix
      assert Pattern.overlap("file", "/data/{}.csv", "data/{}.csv") == :suffix
      assert Pattern.overlap("file", "/data/{}.csv", "{}.csv") == nil
    end

    test "the suffix needs a constant folder at the same place on both sides" do
      assert Pattern.overlap("file", "/out/orders/{}.csv", "/in/{}/{}.csv") == nil
      assert Pattern.overlap("file", "/out/a/orders/{}/{}.csv", "/in/orders/{}/{}.csv") == :suffix
      assert Pattern.overlap("file", "/out/{}.csv", "/in/{}.csv") == nil
    end

    test "no suffix across **" do
      assert Pattern.overlap("file", "/out/orders/**/{}.csv", "/in/orders/x/{}.csv") == nil
    end

    test "a whole placeholder segment stands for any segments" do
      assert Pattern.overlap("file", "${export.dir}/orders/{}.csv", "/srv/x/orders/a.csv") ==
               :suffix

      assert Pattern.overlap("file", "/${base}/orders/{}.csv", "/srv/x/orders/a.csv") == :pattern
    end
  end

  describe "overlap/3 for http" do
    test "needs the same method or ANY" do
      assert Pattern.overlap("http", "GET /owners/{}", "GET /owners/42") == :pattern
      assert Pattern.overlap("http", "ANY /owners/{}", "DELETE /owners/42") == :pattern
      assert Pattern.overlap("http", "GET /owners/{}", "PUT /owners/42") == nil
    end

    test "{} is one segment, ** any number" do
      assert Pattern.overlap("http", "GET /files/{}", "GET /files/a/b") == nil
      assert Pattern.overlap("http", "GET /files/**", "GET /files") == :pattern
    end

    test "other technologies define no patterns" do
      assert Pattern.overlap("amqp", "orders", "orders") == nil
    end
  end

  describe "variables_fit?/2" do
    defp http(address, variables \\ nil) do
      attributes = %{"contract" => %{"technology" => "http", "address" => address}}
      if variables, do: Map.put(attributes, "http", %{"variables" => variables}), else: attributes
    end

    defp vars(types), do: Enum.map(types, &%{"name" => "v", "type" => &1})

    test "constant segments must fit the typed variable at their place" do
      typed = http("GET /owners/{}/pets/{}", vars(["integer", "uuid"]))
      uuid = "3f2504e0-4f89-11d3-9a0c-0305e82c3301"

      assert Pattern.variables_fit?(http("GET /owners/7/pets/" <> uuid), typed)
      refute Pattern.variables_fit?(http("GET /owners/7/pets/new"), typed)
      refute Pattern.variables_fit?(typed, http("GET /owners/x/pets/" <> uuid))
      assert Pattern.variables_fit?(http("GET /owners/{}/pets/{}"), typed)

      assert Pattern.variables_fit?(http("GET /a/1.5"), http("GET /a/{}", vars(["number"])))
      assert Pattern.variables_fit?(http("GET /a/On"), http("GET /a/{}", vars(["boolean"])))
      refute Pattern.variables_fit?(http("GET /a/maybe"), http("GET /a/{}", vars(["boolean"])))
    end

    test "what cannot be told fits" do
      int = vars(["integer"])
      assert Pattern.variables_fit?(http("GET /a/new"), http("GET /a/{}", vars(["text"])))
      assert Pattern.variables_fit?(http("GET /a/new"), http("GET /a/{}"))
      assert Pattern.variables_fit?(http("GET /a/new.html"), http("GET /a/{}.html", int))
      assert Pattern.variables_fit?(http("GET /a/new/b"), http("GET /a/{}", int))
      assert Pattern.variables_fit?(http("GET /a/**"), http("GET /a/{}", int))
      assert Pattern.variables_fit?(http("GET /a/new"), %{})
    end
  end

  test "best_overlap/3 prefers pattern over suffix, and gives nil without any" do
    assert Pattern.best_overlap("file", ["/a/orders/{}.csv"], ["/b/orders/{}.csv"]) == :suffix
    assert Pattern.best_overlap("file", [], ["/b/orders/{}.csv"]) == nil
  end

  ## Properties

  defp literal,
    do: StreamData.string(Enum.concat([?a..?c, [?., ?-]]), min_length: 1, max_length: 3)

  defp segment do
    StreamData.frequency([
      {6,
       StreamData.list_of(StreamData.one_of([literal(), StreamData.member_of(["{}", "*", "?"])]),
         min_length: 1,
         max_length: 3
       )
       |> StreamData.map(&merge/1)},
      {1, StreamData.constant("**")}
    ])
  end

  defp merge(parts) do
    parts
    |> Enum.chunk_by(&if(&1 in ["{}", "*"], do: &1, else: :text))
    |> Enum.map_join(fn
      ["{}" | _] -> "{}"
      ["*" | _] -> "*"
      other -> Enum.join(other)
    end)
  end

  defp path do
    gen all(
          absolute <- StreamData.boolean(),
          segments <- StreamData.list_of(segment(), min_length: 1, max_length: 5)
        ) do
      Pattern.file_path(if(absolute, do: "/", else: "") <> Enum.join(segments, "/"))
    end
  end

  # A concrete path that the pattern stands for.
  defp instance(pattern) do
    {root, rest} =
      case pattern do
        "/" <> rest -> {"/", rest}
        rest -> {"", rest}
      end

    gen all(
          fills <- StreamData.list_of(literal(), length: 64),
          extra <- StreamData.list_of(StreamData.list_of(literal(), max_length: 2), length: 16)
        ) do
      {segments, _} =
        rest
        |> String.split("/", trim: true)
        |> Enum.map_reduce({fills, extra}, fn
          "**", {f, [e | es]} ->
            {e, {f, es}}

          segment, {f, e} ->
            {text, f} = fill(segment, f)
            {[text], {f, e}}
        end)

      root <> (segments |> List.flatten() |> Enum.join("/"))
    end
  end

  # `{}` takes a non-empty text, `*` a text or none, `?` one character.
  defp fill(segment, fills) do
    segment
    |> String.split(~r/(\{\}|\*|\?)/, include_captures: true)
    |> Enum.map_reduce(fills, fn
      "{}", [f | fs] -> {f, fs}
      "*", [f | fs] -> {if(rem(byte_size(f), 2) == 0, do: "", else: f), fs}
      "?", [f | fs] -> {String.first(f), fs}
      text, fs -> {text, fs}
    end)
    |> then(fn {parts, fs} -> {non_empty(Enum.join(parts)), fs} end)
  end

  # A path has no empty segments: a segment of only `*` stands for some text.
  defp non_empty(""), do: "x"
  defp non_empty(text), do: text

  property "overlap is symmetric" do
    check all(a <- path(), b <- path()) do
      assert Pattern.overlap("file", a, b) == Pattern.overlap("file", b, a)
    end
  end

  property "a pattern meets itself" do
    check all(a <- path()) do
      assert Pattern.overlap("file", a, a) == :pattern
    end
  end

  property "a pattern meets every concrete path it stands for" do
    check all(a <- path(), concrete <- instance(a)) do
      assert Pattern.overlap("file", a, concrete) == :pattern
    end
  end

  property "the canonical form is stable" do
    check all(a <- path()) do
      assert Pattern.file_path(a) == a
    end
  end

  property "the order of the candidates does not change best_overlap/3" do
    check all(
            as <- StreamData.list_of(path(), max_length: 4),
            bs <- StreamData.list_of(path(), max_length: 4)
          ) do
      assert Pattern.best_overlap("file", as, bs) ==
               Pattern.best_overlap("file", Enum.reverse(as), Enum.shuffle(bs))
    end
  end

  property "an HTTP pattern covers itself and every concrete path it stands for" do
    check all(a <- path(), concrete <- instance(a)) do
      assert Pattern.covers?("http", "ANY " <> a, "GET " <> a)
      assert Pattern.covers?("http", "ANY " <> a, "GET " <> concrete)
    end
  end

  property "what an HTTP pattern covers, it meets" do
    check all(a <- path(), b <- path()) do
      if Pattern.covers?("http", "ANY " <> a, "GET " <> b),
        do: assert(Pattern.overlap("http", "ANY " <> a, "GET " <> b) == :pattern)
    end
  end

  test "covers?/3 for http needs the method and every path" do
    refute Pattern.covers?("http", "GET /api/**", "POST /api/x")
    assert Pattern.covers?("http", "ANY /**", "GET /")
    refute Pattern.covers?("http", "ANY /x", "GET /**")
    refute Pattern.covers?("file", "/a/**", "/a/b")
  end
end

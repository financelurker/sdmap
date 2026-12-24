# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapUml.Structure.LayoutTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias SdmapSdk.Element
  alias SdmapUml.Structure
  alias SdmapUml.Structure.Layout

  defp class(key, kind, fields, extra \\ %{}) do
    %Element{
      id: "c " <> key,
      type: "unit",
      key: key,
      name: key,
      source: "s",
      attributes: Map.merge(%{"kind" => kind, "fields" => fields}, extra)
    }
  end

  defp field(name, type, generic \\ nil) do
    base = %{"name" => name, "type" => type, "access" => ["private"]}
    if generic, do: Map.put(base, "generic_type", generic), else: base
  end

  # The world of design 7: a method that takes a form and gives a DTO,
  # with shared types, an optional, lists and a cycle back to the DTO.
  defp world do
    [
      %Element{
        id: "artifact",
        type: "artifact",
        key: "artifact",
        name: "app",
        source: "s",
        attributes: %{
          "containers" => %{
            "java.util.List" => %{"holds" => "many"},
            "java.util.Optional" => %{"holds" => "optional"},
            "org.springframework.http.ResponseEntity" => %{"holds" => "one"}
          }
        }
      },
      class("a.OwnerForm", "record", [
        field("firstName", "java.lang.String"),
        field("pets", "java.util.List", "java.util.List<a.PetForm>")
      ]),
      class("a.OwnerDto", "record", [
        field("id", "long"),
        field("pets", "java.util.List", "java.util.List<a.PetDto>")
      ]),
      class("a.PetForm", "record", [field("name", "java.lang.String"), field("type", "a.PetType")]),
      class("a.PetDto", "record", [
        field("type", "a.PetType"),
        field("lastVisit", "java.util.Optional", "java.util.Optional<a.VisitDto>"),
        field("owner", "a.OwnerDto")
      ]),
      class("a.PetType", "enum", [
        %{"name" => "CAT", "type" => "a.PetType", "access" => ["static", "enum"]}
      ]),
      class("a.VisitDto", "record", [field("date", "java.time.LocalDate")]),
      class("a.Base", "class", []),
      class("a.Side", "class", [field("base", "a.Base")], %{"super" => "a.Base"})
    ]
  end

  defp register do
    %Element{
      id: "m",
      type: "function",
      key: "a.C#register(La/OwnerForm;La/Side;)V",
      name: "register(OwnerForm, Side)",
      source: "s",
      attributes: %{
        "parameters" => ["a.OwnerForm", "a.Side"],
        "parameter_names" => ["form", "side"],
        "returns" => "org.springframework.http.ResponseEntity",
        "generic_returns" => "org.springframework.http.ResponseEntity<a.OwnerDto>"
      }
    }
  end

  defp laid_out(elements \\ world()) do
    register() |> Structure.of(Structure.resolver(elements, [])) |> Layout.layout()
  end

  # One line for the size, one per box and one per edge, so that a change
  # of a route shows as a change of its line.
  defp canonical(l) do
    head = %{"width" => l.width, "height" => l.height}

    boxes =
      for b <- l.boxes, do: %{"box" => b.id, "x" => b.x, "y" => b.y, "w" => b.w, "h" => b.h}

    edges =
      for e <- l.edges do
        label = e[:label] && [e.label.text, e.label.x, e.label.y]

        %{
          "edge" => [e.from, e.to],
          "kind" => Atom.to_string(e.kind),
          "points" => Enum.map(e.points, &Tuple.to_list/1),
          "label" => label
        }
      end

    Enum.map_join([head | boxes ++ edges], &(SdmapSpec.CanonicalJson.encode!(&1) <> "\n"))
  end

  defp assert_golden(actual, golden) do
    if System.get_env("SDMAP_UPDATE_GOLDEN") == "1", do: File.write!(golden, actual)

    assert actual == File.read!(golden),
           "golden file differs; run with SDMAP_UPDATE_GOLDEN=1 to update it and review the diff"
  end

  test "matches the golden file" do
    laid_out()
    |> canonical()
    |> assert_golden(Path.expand("golden/structure.layout.jsonl", __DIR__))
  end

  test "the root is on top, each box once, boxes do not overlap" do
    l = laid_out()
    root = Enum.find(l.boxes, & &1.root)
    assert root.y == 0
    assert length(l.boxes) == 9
    assert Enum.uniq_by(l.boxes, & &1.id) == l.boxes

    for a <- l.boxes, b <- l.boxes, a.id < b.id do
      refute overlap?(a, b), "#{a.id} overlaps #{b.id}"
    end

    assert l.width >= Enum.max(Enum.map(l.boxes, &(&1.x + &1.w)))
    assert l.height == Enum.max(Enum.map(l.boxes, &(&1.y + &1.h)))
  end

  test "edges are orthogonal, start at their source and end at their target" do
    l = laid_out()
    by_id = Map.new(l.boxes, &{&1.id, &1})

    for e <- l.edges do
      for [{x1, y1}, {x2, y2}] <- Enum.chunk_every(e.points, 2, 1, :discard),
          do: assert(x1 == x2 or y1 == y2, inspect(e))

      {sx, sy} = hd(e.points)
      {tx, ty} = List.last(e.points)
      assert on_border?(by_id[e.from], sx, sy), inspect(e)
      assert on_border?(by_id[e.to], tx, ty), inspect(e)
    end
  end

  test "no edge runs through a box other than its ends" do
    l = laid_out()

    for e <- l.edges,
        b <- l.boxes,
        b.id not in [e.from, e.to],
        [p, q] <- Enum.chunk_every(e.points, 2, 1, :discard) do
      refute crosses?(b, p, q), "#{inspect(e)} crosses #{b.id}"
    end
  end

  test "a bidirectional association is one line; labels name role and multiplicity" do
    l = laid_out()
    assert Enum.filter(l.edges, &(&1.kind == :back)) == []
    [both] = Enum.filter(l.edges, &(&1.kind == :both))
    assert both.from == "c a.OwnerDto" and both.to == "c a.PetDto"
    assert both.label.text == "pets 0..*"

    labels = for e <- l.edges, e.label, do: e.label.text
    assert "lastVisit 0..1" in labels
    assert "result 1" in labels
    assert Enum.any?(l.edges, &(&1.kind == :generalization and &1.label == nil))
  end

  test "labels at the same target do not overlap" do
    l = laid_out()

    for {_to, edges} <-
          Enum.group_by(Enum.filter(l.edges, &(&1.label && &1.kind != :back)), & &1.to),
        [a, b] <- pairs(edges) do
      {left, right} = if a.label.x <= b.label.x, do: {a, b}, else: {b, a}
      assert left.label.x + String.length(left.label.text) * 8 <= right.label.x, inspect({a, b})
    end
  end

  property "the order of the elements does not change the layout" do
    expected = laid_out()

    check all(shuffled <- StreamData.constant(world()) |> StreamData.map(&Enum.shuffle/1)) do
      assert laid_out(shuffled) == expected
    end
  end

  @tag timeout: 120_000
  property "any structure: boxes apart, edges orthogonal from border to border" do
    check all(
            n <- StreamData.integer(1..12),
            refs <-
              StreamData.list_of(
                StreamData.tuple({StreamData.integer(0..11), StreamData.integer(0..11)}),
                max_length: 24
              )
          ) do
      assert_drawn_well(n, refs)
    end
  end

  # One line of this structure has a part of length zero when it is eased.
  test "a line stays orthogonal where a part of it shrinks to nothing" do
    from = [4, 8, 7, 10, 6, 7, 6, 10, 1, 0, 8, 10, 8, 8, 1]
    to = [6, 10, 8, 4, 5, 9, 1, 6, 4, 6, 9, 1, 0, 5, 7]
    assert_drawn_well(11, Enum.zip(from, to))
  end

  test "a class with two fields of its own type is laid out" do
    assert_drawn_well(10, [{9, 4}, {4, 4}, {3, 9}, {0, 3}, {4, 4}, {4, 0}])
  end

  # `n` classes, the first one the root, with a field for each `{from, to}`.
  defp assert_drawn_well(n, refs) do
    classes =
      for i <- 0..(n - 1) do
        fields =
          for {{a, b}, k} <- Enum.with_index(refs), a == i, b < n, do: field("f#{k}", "a.C#{b}")

        class("a.C#{i}", "class", [field("x", "int") | fields])
      end

    l = classes |> hd() |> Structure.of(Structure.resolver(classes, [])) |> Layout.layout()
    by_id = Map.new(l.boxes, &{&1.id, &1})

    for a <- l.boxes, b <- l.boxes, a.id < b.id, do: refute(overlap?(a, b))

    for e <- l.edges do
      for [{x1, y1}, {x2, y2}] <- Enum.chunk_every(e.points, 2, 1, :discard),
          do: assert(x1 == x2 or y1 == y2)

      assert on_border?(by_id[e.from], elem(hd(e.points), 0), elem(hd(e.points), 1))
      assert on_border?(by_id[e.to], elem(List.last(e.points), 0), elem(List.last(e.points), 1))

      for b <- l.boxes,
          b.id not in [e.from, e.to],
          [p, q] <- Enum.chunk_every(e.points, 2, 1, :discard),
          do: refute(crosses?(b, p, q), "#{inspect(e)} crosses #{b.id}")
    end
  end

  defp pairs(list), do: for(a <- list, b <- list, a != b, do: [a, b])

  defp overlap?(a, b),
    do: a.x < b.x + b.w and b.x < a.x + a.w and a.y < b.y + b.h and b.y < a.y + a.h

  defp on_border?(b, x, y) do
    inside_x = x >= b.x and x <= b.x + b.w
    inside_y = y >= b.y and y <= b.y + b.h
    (inside_x and y in [b.y, b.y + b.h]) or (inside_y and x in [b.x, b.x + b.w])
  end

  # Whether a segment passes through the inside of a box.
  defp crosses?(b, {x1, y1}, {x2, y2}) do
    {lx, hx} = {min(x1, x2), max(x1, x2)}
    {ly, hy} = {min(y1, y2), max(y1, y2)}
    lx < b.x + b.w and hx > b.x and ly < b.y + b.h and hy > b.y
  end
end

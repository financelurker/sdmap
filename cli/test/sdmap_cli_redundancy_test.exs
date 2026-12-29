# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapCliRedundancyTest do
  @moduledoc """
  Nothing shows twice, checked on web maps of the fixtures (VA5 of the
  feedback round): every behaviour box once, no box of generated gRPC
  code, no entry twice in a box or an activity's effects, no step into
  generated code, and the search without the parts of generated code.
  """

  use ExUnit.Case, async: false

  import ExUnit.CaptureIO

  @fixtures Path.expand("../../plugins/jar/test/fixtures", __DIR__)
  @moduletag :tmp_dir

  @maps %{
    "shop" => ["grpc-shop/shop-server.jar", "grpc-shop/checkout-client.jar"],
    "grpc-chain" => [
      "spring-grpc-app/spring-grpc-app.jar",
      "grpc-clients/plain-client.jar",
      "grpc-clients/spring-client.jar",
      "grpc-clients/devh-client.jar"
    ],
    "grpc" => [
      "grpc-app/grpc-app.jar",
      "grpc-spring-app/grpc-spring-app.jar",
      "lognet-app/lognet-app.jar"
    ],
    "http" => ["http-clients-app/http-clients-app.jar", "messaging-app/messaging-app.jar"]
  }

  # Three more profiles of the shop server, each its own namespace.
  @profiles for p <- ["staging", "eu", "us"],
                do:
                  {~c"BOOT-INF/classes/application-#{p}.yml",
                   "spring:\n  application:\n    name: shop-#{p}\n"}

  defp build(dir, name, extra \\ []) do
    sources =
      for {path, i} <- Enum.with_index(@maps[name]) do
        id = "s#{i}"
        jar = Path.join(dir, id <> ".jar")
        File.cp!(Path.join(@fixtures, path), jar)
        if i == 0 and extra != [], do: add_entries(jar, extra)

        %{
          "id" => id,
          "type" => "jar",
          "mode" => "refreshed",
          "options" => %{"path" => id <> ".jar"}
        }
      end

    config = Path.join(dir, "sdmap.json")

    File.write!(
      config,
      JSON.encode!(%{
        "config_version" => "0.1.0",
        "name" => name,
        "snapshot" => "sdmap/snapshot",
        "sources" => sources,
        "outputs" => [
          %{"type" => "json", "path" => "sdmap/json"},
          %{"type" => "webmap", "path" => "sdmap/map"}
        ]
      })
    )

    capture_io(:stderr, fn ->
      capture_io(fn -> assert SdmapCli.run(["run", "--config", config]) == 0 end)
    end)
  end

  defp add_entries(jar, entries) do
    {:ok, files} = :zip.extract(String.to_charlist(jar), [:memory])
    File.rm!(jar)
    {:ok, _} = :zip.create(String.to_charlist(jar), files ++ entries)
  end

  # The data of the web map's script files in `uml/<folder>/`, as
  # `{function, arguments}`.
  defp scripts(dir, glob) do
    for file <- Path.wildcard(Path.join(dir, "sdmap/map/uml/" <> glob)),
        [_, function, args] <- [Regex.run(~r/\ASDMAP_UML\.(\w+)\((.*)\);\n\z/s, File.read!(file))],
        do: {function, JSON.decode!("[" <> args <> "]")}
  end

  # Every box of the web map (roots, boxes of inner diagrams, nested
  # boxes), each with the diagram it is in.
  defp boxes(dir) do
    [{"map", [map]}] = scripts(dir, "map.js")
    roots = for b <- map["roots"], do: {"root", b}
    inner = for {"diagram", [h, d]} <- scripts(dir, "d/*.js"), b <- d["boxes"], do: {h, b}
    Enum.flat_map(roots ++ inner, fn {h, b} -> nested(h, b) end)
  end

  defp nested(h, %{} = box) do
    children = for k <- ["boxes", "children"], %{} = c <- List.wrap(box[k]), do: c
    [{h, box} | Enum.flat_map(children, &nested(h, &1))]
  end

  defp search(dir) do
    [{"search", [search]}] = scripts(dir, "search.js")
    search
  end

  # The entries of the search, each with the number of its element.
  defp entries(search), do: Enum.zip(search["entries"], search["numbers"])

  defp generated_keys(dir) do
    map = dir |> Path.join("sdmap/json/map.json") |> File.read!() |> JSON.decode!()

    for e <- map["elements"],
        get_in(e, ["attributes", "grpc", "generated"]) == true,
        into: MapSet.new(),
        do: e["key"]
  end

  defp duplicates(list),
    do: list |> Enum.frequencies() |> Enum.filter(&(elem(&1, 1) > 1)) |> Enum.map(&elem(&1, 0))

  defp check(dir) do
    boxes = boxes(dir)
    search = search(dir)
    generated = generated_keys(dir)
    key_of = for {[_, _, key | _], n} <- entries(search), into: %{}, do: {n, key}
    key = &Map.fetch!(key_of, &1)

    # (a) Each behaviour box once on the whole map.
    assert duplicates(behaviours(boxes)) == []

    # (b) No box of generated code: it stands behind its setup box.
    assert for({_, %{"element" => n}} <- boxes, is_integer(n), key.(n) in generated, do: key.(n)) ==
             []

    # (c) No entry twice in a box (such as an interface entry per namespace).
    assert Enum.flat_map(boxes, &twice/1) == []

    # (d) No effect twice in an activity, and (e) no step into generated code.
    for flow <- flows(dir) do
      assert duplicates(for([name, tech | _] <- flow["effects"] || [], do: {name, tech})) == []
      refute Enum.any?(labels(flow), &String.contains?(&1, "gRPC generated code"))
    end

    # (f) The search lists no part of generated code but its classes.
    assert listed_parts(search, generated) == []
  end

  defp behaviours(boxes) do
    for {_, b} <- boxes,
        %{"items" => items} <- [b["behaviours"]],
        [_, _, _, _, [_, _, _, _, "behaviour", _, n] | _] <- items,
        do: n
  end

  # The entries of a box that show twice; an entry is the first of its
  # lines (long ones wrap).
  defp twice({_, box}) do
    firsts =
      for(l = [_, _, _, _, "member" | _] <- box["lines"] || [], do: l)
      |> Enum.chunk_by(&List.last/1)
      |> Enum.map(&Enum.at(hd(&1), 3))

    for d <- duplicates(firsts), do: {box["lines"] |> Enum.at(1) |> Enum.at(3), d}
  end

  defp flows(dir),
    do: for({"flows", [_, f | _]} <- scripts(dir, "{f,c}/*.js"), {_, flow} <- f, do: flow)

  defp labels(flow),
    do: for(node <- flow["nodes"], label = Enum.at(node, 2), is_binary(label), do: label)

  defp listed_parts(search, generated) do
    unlisted = MapSet.new(search["unlisted"])

    for {[_, "function", k | _], n} <- entries(search),
        k |> String.split("#") |> hd() |> then(&(&1 in generated)),
        not MapSet.member?(unlisted, n),
        do: k
  end

  for name <- ["shop", "grpc-chain", "grpc", "http"] do
    test "VA5 on the #{name} map: nothing shows twice", %{tmp_dir: dir} do
      build(dir, unquote(name))
      check(dir)
    end
  end

  test "VA5 on the shop map with server profiles: each gRPC method once", %{tmp_dir: dir} do
    build(dir, "shop", @profiles)
    check(dir)

    [api] =
      for {_, b} <- boxes(dir),
          [_, [_, _, _, "gRPC API" <> _, "name" | _] | _] <- [b["lines"] || []],
          do: for([_, _, _, text, "member" | _] <- b["lines"], do: text)

    assert api == ["Pricing/GetQuote()", "Warehouse/Reserve()"]
  end
end

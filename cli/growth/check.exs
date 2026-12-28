# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

# Checks that a whole build and what `query impact` and `query path` read of
# it grow linearly: see "Checking a change" in
# the root AGENTS.md.
#
#   mix run growth/check.exs

# Erlang (26 to 29) overwrites data of the counted process when it counts a
# call while exactly three words of the heap are free and a long garbage
# collection is due: the counting puts two addresses on the stack without
# looking for room. With frame pointers the heap keeps six words free, which
# is enough, so the check runs in an Erlang started with them.
frame_pointers = "+JPperf fp"
options = System.get_env("ELIXIR_ERL_OPTIONS", "")

if :os.type() == {:unix, :linux} and :erlang.system_info(:emu_flavor) == :jit and
     not String.contains?(options, frame_pointers) do
  {_, status} =
    System.cmd("mix", ["run", "--no-compile", "growth/check.exs"],
      cd: Path.dirname(__DIR__),
      env: [{"ELIXIR_ERL_OPTIONS", options <> " " <> frame_pointers}],
      into: IO.stream()
    )

  System.halt(status)
end

Code.require_file("../../spec/test/support/call_count.ex", __DIR__)
Code.require_file("apps.exs", __DIR__)

defmodule SdmapCli.Growth.Check do
  @moduledoc false

  alias SdmapCli.Growth.Apps
  alias SdmapCore.Query
  alias SdmapCore.Query.Index

  # Twice the size may take this many times the calls, links and bytes.
  @limit 2.5
  # Below this many calls, a function is not worth a look.
  @calls 5_000

  # What is known to grow faster, by shape: modules, functions, :links or
  # :bytes. Remove an entry with its cause; a new one needs a reason.
  #
  # A line to a part of a diagram looks at the boxes of its row, and a row
  # can be as wide as the diagram has parts.
  @layout for f <- ~w(clear? gap_above gap_beside), do: {SdmapUml.Layout, f}
  # The class diagram of each method that has one is a structure of its own.
  @structure [SdmapUml.Structure]
  @known %{
    # The effects of an action are a bit set: a byte for eight effects of the
    # whole map.
    web: [
      {SdmapWebmap.Activity, "bytes"},
      {SdmapWebmap.Activity, "count"} | @layout ++ @structure
    ],
    # The generic service is one class that all services extend: its methods
    # have an activity for each of them, and each is reached from each call.
    generic: [
      {SdmapUml.Build, "callees"},
      {SdmapWebmap.Activity, "variant"},
      {SdmapWebmap.Uml, "called_from_outside"}
    ],
    # A field is looked for among all of its class: here an enum that grows.
    # `count` is as in `web`.
    plain: [{SdmapWebmap.Activity, "field"}, {SdmapWebmap.Activity, "count"}],
    # Each method is linked to every rule of the objects it takes, so the
    # links grow with methods times rules. Functions may grow as the links.
    valid: [:links, :bytes | @structure],
    # The diagram of an interface's method shows all that implement it.
    arguments: @layout,
    # The diagram of the application shows all beans.
    messaging: @layout,
    security: @layout,
    # One diagram shows all messages of the application, packed in rows; a
    # box looks at the boxes of the rows above it.
    grpc:
      for(
        f <- ~w(lowest outside raise_sky skyline top),
        do: {SdmapUml.Layout.Diagram, f}
      )
  }

  def run do
    Logger.configure(level: :warning)
    dir = Path.join(System.tmp_dir!(), "sdmap-growth-#{System.pid()}")
    File.mkdir_p!(dir)

    try do
      found = dir |> applications() |> Enum.flat_map(&check/1)
      Enum.each(found, &IO.puts/1)
      if found != [], do: exit({:shutdown, 1})
    after
      File.rm_rf!(dir)
    end
  end

  defp applications(dir) do
    for {shape, {n, twice}} <- Apps.shapes(), size <- [n, twice] do
      {shape, size, Path.join(dir, "#{shape}-#{size}")}
    end
    |> Task.async_stream(
      fn {shape, size, app} = built ->
        Apps.build(shape, size, app)
        built
      end,
      timeout: :infinity
    )
    |> Enum.map(fn {:ok, built} -> built end)
    |> Enum.chunk_every(2)
  end

  defp check([{shape, n, small}, {shape, twice, large}]) do
    {one, two} = {measure(small), measure(large)}
    known = Map.get(@known, shape, [])
    limit = if :links in known, do: @limit * two.links / one.links / 2, else: @limit

    grown =
      for {what, count} <- two,
          before = Map.get(one, what, 0),
          count >= @calls and before > 0 and count / before > limit,
          do: {what, before, count}

    IO.puts(
      "#{shape} #{n} -> #{twice}: calls #{factor(one, two, &is_tuple/1)}, " <>
        "links #{factor(one, two, &(&1 == :links))}, bytes #{factor(one, two, &(&1 == :bytes))}"
    )

    for {what, before, count} <- Enum.sort_by(grown, fn {_, b, c} -> 2 * b - c end),
        not known?(what, known),
        do:
          "  #{shape}: #{name(what)}: #{before} -> #{count}, #{Float.round(count / before, 1)} times"
  end

  defp factor(one, two, which) do
    sum = fn counts -> Enum.sum(for {what, n} <- counts, which.(what), do: n) end
    "x#{Float.round(sum.(two) / sum.(one), 2)}"
  end

  defp known?({module, name, _arity}, known) do
    # An anonymous function counts as the one it is in: "-render/2-fun-0-".
    name = name |> to_string() |> String.replace(~r{^-(.+?)/\d+-.*$}, "\\1")
    module in known or {module, name} in known
  end

  defp known?(what, known), do: what in known

  defp name({m, f, a}), do: Exception.format_mfa(m, f, a)
  defp name(what), do: to_string(what)

  # The calls of each function of SDMap in a build, and what it gives.
  defp measure(dir) do
    config = Path.join(dir, "sdmap.json")
    plugins = SdmapCli.plugins()

    {_, counts} =
      SdmapTest.CallCount.by_function(modules(), fn ->
        {:ok, _} = SdmapCore.acquire(config, plugins)
        {:ok, _} = SdmapCore.build(config, plugins)
        {:ok, _config, built} = SdmapCore.build_map(config, plugins)
        ask(built.elements, built.links)
      end)

    map = dir |> Path.join("out/json/map.json") |> File.read!() |> JSON.decode!()
    files = dir |> Path.join("out/**/*") |> Path.wildcard() |> Enum.filter(&File.regular?/1)
    bytes = files |> Enum.map(&File.stat!(&1).size) |> Enum.sum()
    Map.merge(counts, %{links: length(map["links"]), bytes: bytes})
  end

  # What an entry has to do with a contract that others share, both ways.
  defp ask(elements, links) do
    index = Index.new(elements, links)
    entry = Enum.find(elements, &(&1.type == "operation"))
    shared = Enum.frequencies_by(links, & &1.to)

    effects =
      for e <- elements, e.type in ~w(dataset channel message), do: {-(shared[e.id] || 0), e.id}

    for {_, id} <- effects |> Enum.sort() |> Enum.take(1), entry != nil do
      {:ok, _} = Query.impact(index, [], entry.id, [])
      {:ok, _} = Query.impact(index, [], id, [])
      {:ok, _} = Query.path(index, [], entry.id, id, depth: 20)
    end
  end

  defp modules do
    for {app, _, _} <- Application.loaded_applications(),
        String.starts_with?(to_string(app), "sdmap_"),
        module <- Application.spec(app, :modules),
        do: module
  end
end

SdmapCli.Growth.Check.run()

# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

# Checks that a whole build grows linearly: see "Checking a change" in
# the root AGENTS.md.
#
#   mix run growth/check.exs

Code.require_file("../../spec/test/support/call_count.ex", __DIR__)
Code.require_file("apps.exs", __DIR__)

defmodule SdmapCli.Growth.Check do
  @moduledoc false

  alias SdmapCli.Growth.Apps

  # Twice the size may take this many times the calls, links and bytes.
  @limit 2.5
  # Below this many calls, a function is not worth a look.
  @calls 5_000

  # What is known to grow faster, by shape: modules, functions, :links or
  # :bytes. Remove an entry with its cause; a new one needs a reason.
  #
  # What is in the way of a line is searched among all parts of a diagram.
  @layout for f <- ~w(clear? fed_items gap_above gap_beside part_feeds), do: {SdmapUml.Layout, f}
  # The class diagrams are laid out once per method that shows them.
  @structure [SdmapUml.Structure, SdmapUml.Structure.Layout, SdmapUml.Structure.Route]
  @known %{
    # Searches that are repeated per element, to be replaced by an index.
    web: [
      {SdmapUml.DataModel, "in_refs"},
      {SdmapUml.DataModel, "out_refs"},
      {SdmapUml.DataModel, "own"},
      {SdmapWebmap.Activity, "count"},
      {SdmapSpring.Data, "code_access"},
      {SdmapJar.Analyzer, "read_entry"},
      {SdmapJpa.Analyzer, "lineage"},
      {SdmapJpa.Analyzer, "hierarchy?"}
      | @layout ++ @structure
    ],
    retry: [{SdmapJavaFlow.Classes, "method"}],
    # Each method is linked to every rule of the objects it takes, so the
    # links grow with methods times rules. Functions may grow as the links.
    valid: [:links, :bytes, {SdmapWebmap.Uml, "targets"} | @structure],
    # As for :web.
    conditional: [{SdmapJar.Analyzer, "read_entry"}],
    plain: [{SdmapJar.Analyzer, "read_entry"}],
    # The diagram of an interface's method shows all that implement it.
    arguments: @layout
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
      end)

    map = dir |> Path.join("out/json/map.json") |> File.read!() |> JSON.decode!()
    files = dir |> Path.join("out/**/*") |> Path.wildcard() |> Enum.filter(&File.regular?/1)
    bytes = files |> Enum.map(&File.stat!(&1).size) |> Enum.sum()
    Map.merge(counts, %{links: length(map["links"]), bytes: bytes})
  end

  defp modules do
    for {app, _, _} <- Application.loaded_applications(),
        String.starts_with?(to_string(app), "sdmap_"),
        module <- Application.spec(app, :modules),
        do: module
  end
end

SdmapCli.Growth.Check.run()

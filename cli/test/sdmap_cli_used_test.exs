# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapCliUsedTest do
  # Not async: a build here prints to standard error, which `capture_io(:stderr)`
  # captures for every process at once (see SdmapCliEffectsTest).
  use ExUnit.Case, async: false

  import ExUnit.CaptureIO

  # Whether code in an `Optional`, a stream or a `Mono` runs reads the same in every
  # output. Each endpoint writes to one table there.

  @mvc Path.expand("../../plugins/jar/test/fixtures/mvc-app/mvc-app.jar", __DIR__)

  # What the text beside a write says, or nil if the endpoint never writes. From
  # `returned` on, each calls a method of `Store` that gives back a `Mono` or a stream.
  @writes %{
    "given" => :sure,
    "missing" => nil,
    "elements" => :sure,
    "streamed" => :sure,
    "unfinished" => nil,
    "filtered" => :possible,
    "blocked" => :sure,
    "unstarted" => nil,
    "failed" => :possible,
    "answered" => :sure,
    # Handed to Spring, which subscribes to it, also by way of other methods.
    "returned" => :sure,
    "mapped" => :sure,
    "chained" => :sure,
    # Left alone.
    "ignored" => nil,
    "waited" => :sure,
    # Kept in a list.
    "unknown" => :possible,
    # Two callers of the same method.
    "twice" => nil,
    "twiceUsed" => :sure,
    "read" => :sure,
    "unread" => nil
  }

  @tag :tmp_dir
  test "code runs surely, possibly or never as its result is used", %{tmp_dir: dir} do
    config = config(dir)
    run(["run", "--config", config])
    web = web_effects(Path.join(dir, "web"))

    for {name, writes} <- @writes do
      asked = run(["query", "impact", "GET /used/#{name}", "--config", config])
      assert {name, writes(asked, "write «sql»")} == {name, writes}

      drawn = run(["diagram", "sequence", "GET /used/#{name}", "--config", config])
      assert {name, drawn =~ "write"} == {name, writes != nil}

      assert {name, web[name]} == {name, writes}
    end
  end

  defp writes(text, write) do
    case for line <- String.split(text, "\n"), line =~ write, do: line =~ "possible" do
      [] -> nil
      [possible?] -> if possible?, do: :possible, else: :sure
    end
  end

  defp config(dir) do
    File.cp!(@mvc, Path.join(dir, "app.jar"))
    config = Path.join(dir, "sdmap.json")
    options = %{"path" => "app.jar"}
    source = %{"id" => "app", "type" => "jar", "mode" => "refreshed", "options" => options}

    File.write!(
      config,
      JSON.encode!(%{
        "config_version" => "0.1.0",
        "name" => "App",
        "snapshot" => "snapshot",
        "sources" => [source],
        "outputs" => [%{"type" => "webmap", "path" => "web"}]
      })
    )

    config
  end

  defp run(args) do
    {code, out} =
      with_io(fn ->
        {code, _err} = with_io(:stderr, fn -> SdmapCli.run(args) end)
        code
      end)

    assert code == 0
    out
  end

  # The mark of the one effect of each endpoint in the web map: beside its call or as a
  # step of its own.
  defp web_effects(dir) do
    for file <- Path.wildcard(dir <> "/uml/d/*.js"),
        [_, json] = Regex.run(~r/\A[^(]*\((.*)\);?\s*\z/s, File.read!(file)),
        [_, %{"elements" => elements} | _] <- [JSON.decode!("[" <> json <> "]")],
        {_n, %{"key" => "io.sdmap.mvc.used.UsedController#" <> name} = e} <- elements,
        is_map_key(e, "calls"),
        into: %{} do
      marks =
        for [_call, effects] <- e["effects"] || [], [_, _, _, _, mark | _] <- effects, do: mark

      marks = marks ++ for [_, _, _, _, mark | _] <- accesses(e["calls"]), do: mark

      {name |> String.split("(") |> hd(),
       case Enum.uniq(marks) do
         [] -> nil
         [mark] -> if Bitwise.band(mark, 2) == 2, do: :possible, else: :sure
       end}
    end
  end

  defp accesses(["access", _step, effects | _]), do: effects
  defp accesses(calls) when is_list(calls), do: Enum.flat_map(calls, &accesses/1)
  defp accesses(_other), do: []
end

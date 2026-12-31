# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapCliErrorsTest do
  # Not async: a build here prints to standard error, which `capture_io(:stderr)`
  # captures for every process at once (see SdmapCliEffectsTest).
  use ExUnit.Case, async: false

  import ExUnit.CaptureIO

  # Which handlers of errors run for a method reads the same in every output:
  # only those whose error may come out of it.

  @fixture Path.expand(
             "../../plugins/jar/test/fixtures/web-aspects-app/web-aspects-app.jar",
             __DIR__
           )
  @mvc Path.expand("../../plugins/jar/test/fixtures/mvc-app/mvc-app.jar", __DIR__)
  @returns "io.sdmap.web.api.ReturnsController#"
  @handlers ~w(ApiErrors.badRequest ApiErrors.notFound GlobalErrors.fallback
               ReturnsController.gone ReturnsController.unknown)

  @tag :tmp_dir
  test "a handler is shown where its error may occur, and surely where it always does", %{
    tmp_dir: dir
  } do
    # Without the resolver that Spring asks before any handler, which may answer instead of it.
    {:ok, files} = :zip.unzip(String.to_charlist(@fixture), [:memory])
    files = Enum.reject(files, &String.contains?(to_string(elem(&1, 0)), "FirstResolver"))
    app = Path.join(dir, "without-resolver.jar")
    {:ok, _} = :zip.create(String.to_charlist(app), files)
    config = config(dir, app)
    run(["run", "--config", config])
    web = web_map(Path.join(dir, "web"))

    for {method, {names, note}} <- %{
          # Nothing creates an UnknownReturn. Any other class is one of the JDK.
          "all" => {@handlers -- ["ReturnsController.unknown"], "if the call fails · one of 4"},
          "last" => {@handlers, "if the call fails · one of 5"},
          "old" => {["ReturnsController.gone"], nil},
          "count" => {@handlers -- ["ReturnsController.unknown"], "if the call fails · one of 4"},
          # The error of a handler gets to no other one.
          "gone" => {[], nil}
        } do
      key = Enum.find(Map.keys(web), &String.starts_with?(&1, "#{@returns}#{method}("))
      assert {method, Enum.sort(web[key])} == {method, for(name <- names, do: {name, note})}

      asked = run(["query", "aspects", key, "--config", config])
      only = length(String.split(asked, "only on failure")) - 1
      assert {method, handlers(asked)} == {method, MapSet.new(names)}
      assert {method, only} == {method, if(note, do: length(names), else: 0)}
    end
  end

  # Which errors the handlers got when each method ran in a real Spring Boot application.
  @got %{
    "plain" => [],
    "math" => [],
    "ownthrow" => ["Missing"],
    "owndeep" => ["Missing"],
    "caught" => [],
    "caughtall" => [],
    "wrapped" => ["Closed"],
    "iae" => ["IllegalArgumentException"],
    "ise" => ["IllegalStateException"],
    "uoe" => ["UnsupportedOperationException"],
    "parse" => ["IllegalArgumentException"],
    "opt" => ["NoSuchElementException"],
    "optown" => ["Missing"],
    "jdbcr" => [],
    "jdbcw" => ["DuplicateKeyException"],
    "typed" => ["MethodArgumentTypeMismatchException"],
    "path" => ["MethodArgumentTypeMismatchException"],
    "req" => ["MissingServletRequestParameterException"],
    "valid" => ["HttpMessageNotReadableException", "MethodArgumentNotValidException"],
    "bodyonly" => ["HttpMessageNotReadableException"],
    "io" => ["IOException"],
    "rest" => ["RestClientException"],
    "rse" => ["ResponseStatusException"],
    "npe" => ["NullPointerException"]
  }

  @always ~w(IOException NullPointerException ResponseStatusException)
  @takes @always ++ ~w(IllegalArgumentException IllegalStateException)
  @calls @takes ++ ~w(NoSuchElementException UnsupportedOperationException)
  @library @calls ++ ~w(DataAccessException DuplicateKeyException RestClientException)

  @tag :tmp_dir
  test "the errors that may come out of a method are few, and each that did is one", %{
    tmp_dir: dir
  } do
    run(["run", "--config", config(dir, @mvc)])
    map = dir |> Path.join("json/map.json") |> File.read!() |> JSON.decode!()

    possible =
      for %{"key" => "io.sdmap.mvc.errors.ErrorController#" <> name} = e <- map["elements"],
          into: %{} do
        errors = for error <- e["attributes"]["errors"]["possible"], do: short(error)
        {name |> String.split("(") |> hd(), Enum.sort(errors)}
      end

    for {method, got} <- @got, do: assert({method, got -- possible[method]} == {method, []})

    expected = %{
      "plain" => @always,
      "math" => @always,
      "ownthrow" => ["Missing" | @calls],
      "owndeep" => ["Missing" | @calls],
      # A `catch` stops it, or makes another of it.
      "caught" => @calls,
      "caughtall" => @calls,
      "wrapped" => ["Closed" | @calls],
      # To create an error of the JDK causes no other.
      "iae" => @takes,
      "ise" => @takes,
      "uoe" => ["UnsupportedOperationException" | @takes],
      "parse" => @calls,
      "opt" => @calls,
      "optown" => ["Missing" | @calls],
      "jdbcr" => @library,
      "jdbcw" => @library,
      "rest" => @library,
      "rse" => @library,
      # Spring causes these before the method runs.
      "typed" => ["MethodArgumentTypeMismatchException" | @takes],
      "path" => ["MethodArgumentTypeMismatchException" | @takes],
      "req" => ["MissingServletRequestParameterException" | @takes],
      "valid" => @got["valid"] ++ @takes,
      "bodyonly" => @got["bodyonly"] ++ @takes,
      "io" => @calls,
      "npe" => @calls,
      # Who calls these gets their errors.
      "<init>" => [],
      "lambda$optown$0" => []
    }

    assert possible == Map.new(expected, fn {method, errors} -> {method, Enum.sort(errors)} end)
  end

  defp short(error), do: error |> String.split(".") |> List.last()

  defp config(dir, fixture) do
    File.cp!(fixture, Path.join(dir, "app.jar"))
    config = Path.join(dir, "sdmap.json")

    File.write!(
      config,
      JSON.encode!(%{
        "config_version" => "0.1.0",
        "name" => "App",
        "snapshot" => "snapshot",
        "sources" => [
          %{
            "id" => "app",
            "type" => "jar",
            "mode" => "refreshed",
            "options" => %{"path" => "app.jar"}
          }
        ],
        "outputs" => [
          %{"type" => "json", "path" => "json"},
          %{"type" => "webmap", "path" => "web"}
        ]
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

  # The handlers that a text names, by class and method.
  defp handlers(text) do
    for [_, class, method] <-
          Regex.scan(~r/\.(\w+)#(\w+)\([^\t ]*  \S+\([^\n]*after_throwing/, text),
        do: "#{class}.#{method}",
        into: MapSet.new()
  end

  # The handlers round each method in the web map, with their notes, by its key.
  defp web_map(dir) do
    for file <- Path.wildcard(dir <> "/uml/d/*.js"),
        [_, json] = Regex.run(~r/\A[^(]*\((.*)\);?\s*\z/s, File.read!(file)),
        [_, %{"elements" => elements} | _] <- [JSON.decode!("[" <> json <> "]")],
        {_n, %{"key" => key, "type" => "function"} = e} <- elements,
        into: %{} do
      own = List.flatten([get_in(e, ["aspects", "own"]) || []])

      {key,
       for(
         [name, "code", note] <- Enum.chunk_every(own, 3, 1),
         name in @handlers,
         do: {name, note}
       )}
    end
  end
end

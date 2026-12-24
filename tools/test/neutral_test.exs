# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapTools.NeutralTest do
  use ExUnit.Case, async: true
  doctest SdmapTools.Neutral

  alias SdmapTools.Neutral

  test "finds names in strings, word lists and atoms, but not in docs and comments" do
    code = ~S"""
    defmodule A do
      @moduledoc "Reads java.util.Map."
      # java.util.Set
      @many ~w(java.util.List org.springframework.http.ResponseEntity)
      @doc "See javax.inject.Inject."
      def a(key), do: String.starts_with?(key, "java.") or key == :"reactor.core.publisher.Mono"
      def b, do: "https://github.com/org.a.b, org.example.Order, demo.java.txt"
    end
    """

    assert Neutral.names("a.ex", code) ==
             ~w(java. java.util.List org.springframework.http.ResponseEntity reactor.core.publisher.Mono)
  end

  test "finds names in the quoted texts of JavaScript" do
    code = """
    // "java.util.Set"
    /* 'java.util.Map' */
    const y = io.y + java.util; // it's fine
    const t = "java.util.List", u = `${io.y}`;
    """

    assert Neutral.names("a.js", code) == ["java.util.List"]
  end

  test "the outputs of this repository hold no names that are not listed" do
    root = Path.expand("..", File.cwd!())

    files =
      for scope <- Neutral.scopes(),
          path <- SdmapTools.Spdx.list_files(Path.join(root, scope)),
          do: {scope <> "/" <> path, File.read!(Path.join([root, scope, path]))}

    assert files != []
    assert Neutral.check(files, Neutral.known()) == []
  end
end

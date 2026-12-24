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

    assert Neutral.names("a.ex", code, []) ==
             ~w(java. java.util.List org.springframework.http.ResponseEntity reactor.core.publisher.Mono)
  end

  test "finds names in the quoted texts of JavaScript" do
    code = """
    // "java.util.Set"
    /* 'java.util.Map' */
    const y = io.y + java.util; // it's fine
    const t = "java.util.List", u = `${io.y}`;
    """

    assert Neutral.names("a.js", code, []) == ["java.util.List"]
  end

  test "finds technologies as whole words, each as often as it is there" do
    code = ~S"""
    defmodule A do
      @doc "Shows gRPC."
      # grpc
      @shown ~w(kind grpc sql)
      def a(%{"contract" => %{"technology" => "grpc"}} = e), do: e.attributes[:sql]
      def b(e), do: "#{e.name} Grpc API at http://a.example/"
      def c(e), do: :erlang.phash2({e, "mysql", "grpc_service", "org.grpc.Stub.Call"})
    end
    """

    assert Neutral.names("a.ex", code, ~w(erlang grpc http sql)) ==
             ~w(grpc grpc grpc grpc org.grpc.Stub.Call sql sql)
  end

  test "finds technologies in JavaScript code outside its comments" do
    code = """
    // e.attributes.sql
    var maven = e.attributes.maven;
    var x = attributes.kind;
    """

    assert Neutral.names("a.js", code, ~w(maven sql)) == ["maven", "maven"]
  end

  test "finds how a language writes names" do
    code = ~S'def a(k), do: k =~ "#<init>(" or k in ["x#lambda$1", "<clinit>", "<init>"]'
    assert Neutral.names("a.ex", code, []) == ~w(<clinit> <init> <init> lambda$)
  end

  test "a listed name may not be there more often, nor less often without a new number" do
    file = fn n -> {"a.ex", inspect(List.duplicate("grpc", n))} end
    known = %{"a.ex" => ["grpc", "grpc"]}
    assert Neutral.check([file.(2)], ["grpc"], known) == []
    assert Neutral.check([file.(4)], ["grpc"], known) == [{"a.ex", :new, "grpc"}]
    assert Neutral.check([file.(1)], ["grpc"], known) == [{"a.ex", :gone, "grpc"}]
  end

  test "takes the technologies from the repository" do
    words = Neutral.words(Path.expand("..", File.cwd!()))
    assert Enum.all?(~w(beam grpc java kafka spring sql), &(&1 in words))
    refute Enum.any?(~w(file map schedule web webmap), &(&1 in words))
  end

  test "the outputs of this repository hold no names that are not listed" do
    root = Path.expand("..", File.cwd!())

    files =
      for scope <- Neutral.scopes(),
          path <- SdmapTools.Spdx.list_files(Path.join(root, scope)),
          do: {scope <> "/" <> path, File.read!(Path.join([root, scope, path]))}

    assert files != []
    assert Neutral.check(files, Neutral.words(root), Neutral.known()) == []
  end
end

# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: Apache-2.0

defmodule SdmapSdk.GraphTest do
  use ExUnit.Case, async: true

  alias SdmapSdk.Graph

  doctest Graph

  test "joining does not depend on the order and keeps what is there" do
    a = %{
      "kind" => "relationship",
      "properties" => [%{"name" => "stars", "type" => "int"}],
      "ends" => [%{"from" => "User", "to" => "Movie"}]
    }

    b = %{
      "kind" => "relationship",
      "properties" => [%{"name" => "at"}, %{"name" => "stars", "type" => "java.lang.Integer"}],
      "identifier" => ["at"],
      "ends" => [%{"to" => "Movie"}, %{"from" => "User", "to" => "Movie"}]
    }

    joined = Graph.join([a, b])
    assert joined == Graph.join([b, a])
    assert joined == Graph.join([joined, a])

    assert joined == %{
             "kind" => "relationship",
             "identifier" => ["at"],
             "properties" => [%{"name" => "at"}, %{"name" => "stars", "type" => "int"}],
             "ends" => [%{"to" => "Movie"}, %{"from" => "User", "to" => "Movie"}]
           }
  end
end

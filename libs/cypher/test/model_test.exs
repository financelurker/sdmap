# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapCypher.ModelTest do
  use ExUnit.Case, async: true

  alias SdmapCypher.Model

  defp relation(field, type, target, opts \\ []) do
    %{
      field: field,
      type: type,
      incoming: opts[:incoming] || false,
      held: opts[:held],
      target_path: opts[:path] || [field],
      target: target
    }
  end

  defp model do
    %{
      "Person" => %{
        labels: ["Person"],
        type: nil,
        properties: [{"name", "name", "String", true}],
        relations: [
          relation("roles", "PLAYED", "Film", held: "Role", path: ["roles", "film"]),
          relation("friends", "KNOWS", "Person")
        ]
      },
      "Film" => %{
        labels: ["Film", "Work"],
        type: nil,
        properties: [],
        relations: [relation("studio", nil, "Studio")]
      },
      "Studio" => %{labels: ["Studio"], type: nil, properties: [], relations: []},
      "Role" => %{
        labels: [],
        type: "PLAYED",
        properties: [{"as", "as", "String", false}],
        relations: [
          relation("person", nil, "Person", incoming: true),
          relation("film", nil, "Film")
        ]
      }
    }
  end

  defp access(entity, how, depth \\ :all) do
    for {type, {_, name}, attrs} <- Model.access(model(), entity, how, depth),
        do: {type, name, for(v <- attrs["via"] || [], do: v["path"])}
  end

  test "loading and saving reach as far as the depth, circles included" do
    own = [{"reads", "Person", []}]

    near = [
      {"reads", "PLAYED", ["roles"]},
      {"reads", "Film", ["roles.film"]},
      {"reads", "Work", ["roles.film"]},
      {"reads", "KNOWS", ["friends"]}
    ]

    assert access("Person", :load, 0) == own
    assert Enum.sort(access("Person", :load, 1)) == Enum.sort(own ++ near)

    assert Enum.sort(access("Person", :load)) ==
             Enum.sort([{"reads", "Studio", ["roles.film.studio"]} | own ++ near])

    assert {"writes", "Studio", ["roles.film.studio"]} in access("Person", :save)
  end

  test "deleting takes the entity's own relationships, counting only the entity" do
    assert Enum.sort(access("Person", :delete)) == [
             {"writes", "KNOWS", ["friends"]},
             {"writes", "PLAYED", ["roles"]},
             {"writes", "Person", []}
           ]

    assert access("Film", :count) == [{"reads", "Film", []}, {"reads", "Work", []}]
  end

  test "an entity that is a relationship leads to both ends" do
    assert Model.refs(model(), "Role") == [{:relationship, "PLAYED"}]
    assert Model.closure(model(), ["Role"]) == ["Film", "Person", "Role", "Studio"]
    assert access("Role", :delete) == [{"writes", "PLAYED", []}]
    assert {"writes", "Person", ["person"]} in access("Role", :save)

    assert [{{:relationship, "PLAYED"}, %{properties: [{"as", "String"}], ends: ends}}] =
             Model.facts(model(), "Role")

    assert ends == [{"Person", "Film"}, {"Person", "Work"}]

    assert {"Role", {:relationship, "PLAYED"}, [{"as", "as"}], false} in Model.mappings(
             model(),
             "Role"
           )
  end

  test "a class that is not in the model is stored as nothing" do
    assert Model.refs(model(), "Other") == []
    assert Model.closure(model(), ["Other"]) == []
    refute Model.node?(model(), "Role")
  end
end

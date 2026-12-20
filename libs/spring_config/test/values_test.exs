# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapSpringConfig.ValuesTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias SdmapSpringConfig.Values, as: ConfigValues

  doctest SdmapSpringConfig

  defp files(pairs),
    do: for({path, content} <- pairs, do: %{path: path, entry: "B/" <> path, content: content})

  defp read(pairs), do: pairs |> files() |> ConfigValues.read()

  defp values(config, key),
    do: for(c <- ConfigValues.value(config, key), do: {c.profile, c.value})

  test "config/ overrides the root, .properties overrides YAML, later documents earlier ones" do
    config =
      read([
        {"application.yml", "a: yml\nb: yml\nc: yml\n---\nc: yml-2\n"},
        {"application.properties", "a=props\nd=root\n"},
        {"config/application.yml", "d: config\n"},
        {"messages.properties", "a=not-config\n"}
      ])

    assert values(config, "a") == [{"default", "props"}]
    assert values(config, "b") == [{"default", "yml"}]
    assert values(config, "c") == [{"default", "yml-2"}]
    assert values(config, "d") == [{"default", "config"}]
    assert ConfigValues.value(config, "missing") == []
  end

  test "profiles from file names and YAML documents give one candidate per distinct value" do
    config =
      read([
        {"application.yml",
         "topic: orders\n---\nspring:\n  config:\n    activate:\n      on-profile: dev\ntopic: orders-dev\n" <>
           "---\nspring.profiles: \"!prod\"\ntopic: never\n"},
        {"application-prod.properties", "topic=orders\n"},
        {"application-stage.properties", "other=x\n"},
        {"application-cloud.yml", "topic: orders-cloud\n"}
      ])

    assert ConfigValues.profiles(config) == ["default", "cloud", "dev", "prod", "stage"]

    assert values(config, "topic") == [
             {"default", "orders"},
             {"cloud", "orders-cloud"},
             {"dev", "orders-dev"}
           ]

    [default | _] = ConfigValues.value(config, "topic")
    assert default.sources == [%{key: "topic", file: "B/application.yml", profile: "default"}]
  end

  test "resolves placeholders with defaults, nested, per profile" do
    config =
      read([
        {"application.properties", "base=shop\nname=${base}-${suffix:app}\n"},
        {"application-eu.properties", "suffix=eu\n"}
      ])

    assert {:ok, [default, eu]} = ConfigValues.resolve(config, "topic.${name}")
    assert {default.value, default.profile} == {"topic.shop-app", "default"}
    assert {eu.value, eu.profile} == {"topic.shop-eu", "eu"}

    assert eu.sources == [
             %{key: "base", file: "B/application.properties", profile: "default"},
             %{key: "name", file: "B/application.properties", profile: "default"},
             %{key: "suffix", file: "B/application-eu.properties", profile: "eu"}
           ]

    assert {:ok, [%{value: "plain", sources: []}]} = ConfigValues.resolve(config, "plain")
    assert {:ok, [%{value: "x-fallback"}]} = ConfigValues.resolve(config, "x-${nope:fallback}")
    assert {:ok, [%{value: "x-"}]} = ConfigValues.resolve(config, "x-${nope:}")
  end

  test "reports unresolved placeholders, cycles and too deep nesting" do
    config =
      read([
        {"application.properties",
         "a=${b}\nb=${a}\n" <>
           Enum.map_join(0..9, "\n", &"d#{&1}=${d#{&1 + 1}}") <> "\nd10=end\n"}
      ])

    assert ConfigValues.resolve(config, "${missing}") == {:error, {:unresolved, "missing"}}
    assert ConfigValues.resolve(config, "${a}") == {:error, {:cycle, "a"}}
    assert ConfigValues.resolve(config, "${d0}") == {:error, :too_deep}
    assert {:ok, [%{value: "end"}]} = ConfigValues.resolve(config, "${d3}")
  end

  test "never uses the values of secret keys" do
    config =
      read([
        {"application.properties", "db.password=hunter2\napi.token=t0k3n\nname=${db.password}\n"},
        {"application.yml", "spring:\n  datasource:\n    credentials: c\n"}
      ])

    assert ConfigValues.value(config, "db.password") == []
    assert ConfigValues.value(config, "spring.datasource.credentials") == []
    assert ConfigValues.resolve(config, "${api.token}") == {:error, {:unresolved, "api.token"}}
    assert ConfigValues.resolve(config, "${name}") == {:error, {:unresolved, "db.password"}}

    assert ConfigValues.resolve(config, "${db.password:default}") ==
             {:error, {:unresolved, "db.password"}}
  end

  test "keeps only the shape of a secret value: its placeholder names, a default, or other text" do
    config =
      read([
        {"application.properties",
         "a.password=${DB_PASSWORD}\nb.secret= ${X} ${Y:fallback} \nc.token=t0k3n\n" <>
           "d.key=jdbc:${HOST}\ne.password=\n"},
        {"application-dev.properties", "a.password=${DEV_PASSWORD}\n"}
      ])

    assert ConfigValues.secret(config, "default", "a.password") ==
             {:ok, {:placeholders, ["DB_PASSWORD"], false}, "B/application.properties"}

    assert {:ok, {:placeholders, ["DEV_PASSWORD"], false}, _} =
             ConfigValues.secret(config, "dev", "a.password")

    assert {:ok, {:placeholders, ["X", "Y"], true}, _} =
             ConfigValues.secret(config, "dev", "b.secret")

    assert {:ok, :literal, _} = ConfigValues.secret(config, "default", "c.token")
    assert {:ok, :literal, _} = ConfigValues.secret(config, "default", "d.key")
    assert {:ok, :empty, _} = ConfigValues.secret(config, "default", "e.password")
    assert ConfigValues.secret(config, "default", "f.password") == :error

    refute inspect(config) =~ "t0k3n"
    refute inspect(config) =~ "fallback"
    refute inspect(config) =~ "jdbc"
  end

  property "the order of the files does not change the result" do
    pairs = [
      {"application.yml", "a: 1\nb: ${a}\n---\nspring.profiles: x\na: 2\n"},
      {"application.properties", "a=3\n"},
      {"config/application.properties", "b=${a}-c\n"},
      {"application-x.properties", "a=4\n"}
    ]

    expected = {ConfigValues.resolve(read(pairs), "${b}"), ConfigValues.value(read(pairs), "a")}

    check all(ranks <- list_of(integer(), length: length(pairs))) do
      order = ranks |> Enum.zip(pairs) |> Enum.sort_by(&elem(&1, 0)) |> Enum.map(&elem(&1, 1))

      assert {ConfigValues.resolve(read(order), "${b}"), ConfigValues.value(read(order), "a")} ==
               expected
    end
  end
end

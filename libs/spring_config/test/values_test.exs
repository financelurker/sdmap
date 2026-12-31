# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapSpringConfig.ValuesTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias SdmapJavaArchive.Zip
  alias SdmapSdk.Element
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

  defp archive(files) do
    files = for {name, content} <- files, do: {String.to_charlist(name), content}
    {:ok, {_, bytes}} = :zip.create(~c"app.jar", files, [:memory])
    bytes
  end

  test "read_artifacts/3 reads the files below the classpath root of the layout" do
    jar =
      archive([
        {"application.properties", "at=root\n"},
        {"BOOT-INF/classes/application.properties", "at=boot\n"},
        {"BOOT-INF/classes/other.properties", "other=1\n"},
        {"WEB-INF/classes/config/application.yml", "at: war\n"}
      ])

    at = fn layout ->
      read = fn "app" -> {:ok, jar} end

      {:ok, config} =
        ConfigValues.read_artifacts([jar("app", layout)], read, Zip.default_limits())

      assert ConfigValues.value(config, "other") == []
      for c <- ConfigValues.value(config, "at"), do: {c.value, hd(c.sources).file}
    end

    assert at.("jar") == [{"root", "application.properties"}]
    assert at.("spring-boot") == [{"boot", "BOOT-INF/classes/application.properties"}]
    assert at.("war") == [{"war", "WEB-INF/classes/config/application.yml"}]
    assert at.("ear") == []
  end

  test "read_artifacts/3 passes on why an artifact cannot be read" do
    read =
      &ConfigValues.read_artifacts([jar("app", "jar")], fn "app" -> &1 end, Zip.default_limits())

    assert read.({:error, :gone}) == {:error, :gone}
    assert {:error, _} = read.({:ok, "no archive"})
  end

  test "read_artifacts/3 reads the files of bundled JARs behind those of the application" do
    jars = %{
      "app" => archive([{"application.properties", "at=app\n"}]),
      "core" => archive([{"application.properties", "at=core\n"}, {"more.properties", ""}]),
      "other" => archive([{"application.yml", "at: other\nof: other\n"}]),
      "broken" => "no archive"
    }

    artifacts = for source <- ~w(app broken core other), do: jar(source, "jar")
    read = &{:ok, jars[&1]}
    {:ok, config} = ConfigValues.read_artifacts(artifacts, read, Zip.default_limits())
    assert [%{value: "app"}] = ConfigValues.value(config, "at")
    assert [%{value: "other"}] = ConfigValues.value(config, "of")
  end

  defp jar(source, layout) do
    SdmapSdk.Element.new("artifact", source, "artifact",
      name: source,
      attributes: %{"layout" => layout}
    )
  end

  describe "a module" do
    defp element(type, source, attributes, parent \\ nil),
      do: Element.new(type, source, source, name: source, parent: parent, attributes: attributes)

    defp app(source, layout \\ "spring-boot") do
      app = element("artifact", source, %{"layout" => layout})
      [app, element("library", source, %{"sha256" => "1f"}, app.id)]
    end

    test "is run with the files of the applications that bundle it, each read once" do
      module = element("artifact", "core", %{"layout" => "jar", "sha256" => "1f"})
      other = element("artifact", "other", %{"layout" => "jar", "sha256" => "2f"})

      elements =
        [module, other] ++ app("shop") ++ app("bill") ++ app("broken") ++ app("all", "ear")

      read = fn source, "artifact" ->
        send(self(), {:read, source})
        file = {"BOOT-INF/classes/application.properties", "at=" <> source}
        if source == "broken", do: {:error, :gone}, else: {:ok, archive([file])}
      end

      applications = ConfigValues.applications([module, other], elements, read)

      assert [{"core", [{"all", []}, {"bill", [bill]}, {"shop", [shop]}]}] =
               Map.to_list(applications)

      assert {bill.path, bill.content} == {"application.properties", "at=bill"}
      assert shop.content == "at=shop"

      for source <- ~w(bill broken shop), do: assert_received({:read, ^source})

      refute_received {:read, _}
    end

    test "uses the application's file instead of its own of the same path" do
      own =
        files([
          {"application.properties", "a=core\nonly=core\n"},
          {"application-dev.properties", "a=core-dev\n"}
        ])

      app = {"shop", files([{"application.properties", "a=shop\nb=${a}!\n"}])}
      config = ConfigValues.bundled(own, [app])

      assert values(config, "a") == [{"default", "shop"}, {"dev", "core-dev"}]

      assert {:ok, [%{value: "shop!"}, %{value: "core-dev!"}]} =
               ConfigValues.resolve(config, "${b}")

      assert values(config, "only") == []
      assert ConfigValues.bundled(own, []) == ConfigValues.read(own)

      assert own |> ConfigValues.used([app]) |> Enum.map(& &1.path) == [
               "application-dev.properties"
             ]

      assert ConfigValues.used(own, [app, {"bill", []}]) == own
    end

    test "has the values of each application, each with its own profiles" do
      shop = [
        {"application.properties", "a=shop\npassword=x\n"},
        {"application-dev.properties", "a=shop-dev\n"}
      ]

      bill = [{"application-dev.properties", "b=2\n"}, {"application.yml", "a: bill\n"}]
      config = ConfigValues.bundled([], [{"shop", files(shop)}, {"bill", files(bill)}])

      assert values(config, "a") == [
               {"default", "shop"},
               {"default", "bill"},
               {"dev", "shop-dev"}
             ]

      # No value of the one application reaches the other.
      assert values(config, "b") == [{"dev", "2"}]
      assert {:ok, [%{value: "bill-2"}]} = ConfigValues.resolve(config, "${a}-${b}")

      assert config |> ConfigValues.profiles() |> Enum.map(&ConfigValues.profile_name/1) ==
               ~w(default default dev dev)

      assert [{"password", "default", _, _}] = ConfigValues.secrets(config)
      # The same configuration twice counts once.
      same = [{"shop", files(shop)}, {"copy", files(shop)}]
      assert ConfigValues.bundled([], same) == ConfigValues.read(files(shop))
    end
  end

  test "namespaces/1 gives each namespace of the profiles once, with where it came from" do
    config =
      read([
        {"application.properties", "spring.application.name=${app}\napp= shop \n"},
        {"application-dev.properties", "app=shop\n"},
        {"application-test.properties", "spring.application.name=-\n"}
      ])

    from = &%{"part" => "namespace", "key" => &1, "file" => "B/" <> &2, "profile" => &3}
    name = from.("spring.application.name", "application.properties", "default")

    assert ConfigValues.namespaces(config) == [
             {nil, [from.("spring.application.name", "application-test.properties", "test")]},
             {"shop",
              [
                from.("app", "application.properties", "default"),
                name,
                from.("app", "application-dev.properties", "dev"),
                name
              ]}
           ]

    assert ConfigValues.namespaces(read([])) == [{nil, []}]
    assert ConfigValues.namespace(read([]), "default") == {nil, []}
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

# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapMavenTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias SdmapMaven.{Pom, Project}

  doctest Pom
  doctest Project

  @parent "<parent><groupId>g</groupId><artifactId>root</artifactId><version>1</version>"

  defp load(files, opts \\ []) do
    read = fn path ->
      with :error <- Map.fetch(files, path), do: {:error, :enoent}
    end

    Project.load(read, opts)
  end

  defp root(content),
    do:
      "<project><groupId>g</groupId><artifactId>root</artifactId><version>1</version>" <>
        "<packaging>pom</packaging>#{content}</project>"

  defp child(artifact, content \\ "", parent \\ ""),
    do:
      "<project>#{@parent}#{parent}</parent><artifactId>#{artifact}</artifactId>#{content}</project>"

  defp module(project, pom), do: Enum.find(project.modules, &(&1.pom == pom))

  defp profiles(content), do: "<profiles>#{content}</profiles>"
  defp profile(id, content), do: "<profile><id>#{id}</id>#{content}</profile>"

  test "a module inherits from the parents in the project and replaces properties" do
    project =
      load(%{
        "pom.xml" =>
          root("""
          <modules><module>core</module><module>web/pom.xml</module></modules>
          <properties><out>build</out><name>${out}-x</name></properties>
          <build><directory>${project.basedir}/${out}</directory></build>
          """),
        "core/pom.xml" => child("core"),
        "web/pom.xml" =>
          child(
            "web",
            "<version>${revision}</version><packaging>war</packaging>" <>
              "<properties><revision>2</revision></properties>" <>
              "<build><finalName>${name}-${project.parent.version}-${project.version}</finalName></build>"
          )
      })

    assert project.problems == []
    assert project.poms == ["core/pom.xml", "pom.xml", "web/pom.xml"]

    assert %{
             group: "g",
             artifact: "core",
             version: "1",
             packaging: "jar",
             directory: "core/build",
             final_name: "core-1"
           } = module(project, "core/pom.xml")

    assert %{version: "2", packaging: "war", directory: "web/build", final_name: "build-x-1-2"} =
             module(project, "web/pom.xml")
  end

  test "finds nested modules, and parents that do not list the module" do
    project =
      load(%{
        "pom.xml" => root("<modules><module>a</module></modules>"),
        "a/pom.xml" =>
          child("a", "<packaging>pom</packaging><modules><module>b</module></modules>"),
        "a/b/pom.xml" =>
          "<project><parent><groupId>g</groupId><artifactId>base</artifactId><version>1</version>" <>
            "<relativePath>../../base</relativePath></parent><artifactId>b</artifactId></project>",
        "base/pom.xml" => child("base", "<version>7</version>")
      })

    assert Enum.map(project.modules, & &1.pom) == ["a/b/pom.xml", "a/pom.xml", "pom.xml"]
    assert "base/pom.xml" in project.poms
    assert module(project, "a/b/pom.xml").version == "7"
  end

  test "a POM at the parent's path that is another project is not the parent" do
    other = child("core", "", "<relativePath/>") |> String.replace("root", "elsewhere")

    project =
      load(%{
        "pom.xml" =>
          root(
            "<modules><module>core</module><module>x</module></modules><build><directory>out</directory></build>"
          ),
        "core/pom.xml" => other,
        "x/pom.xml" => String.replace(child("x"), "root", "elsewhere")
      })

    assert module(project, "core/pom.xml").directory == "core/target"
    assert module(project, "x/pom.xml").directory == "x/target"
  end

  test "reports what is missing, malformed or outside, and survives cycles" do
    project =
      load(%{
        "pom.xml" =>
          root(
            "<modules><module>gone</module><module>bad</module><module>../up</module>" <>
              "<module>/etc</module><module>loop</module></modules>"
          ),
        "bad/pom.xml" => "<project>",
        "loop/pom.xml" =>
          "<project><parent><groupId>g</groupId><artifactId>loop</artifactId><relativePath>pom.xml</relativePath></parent>" <>
            "<artifactId>loop</artifactId><version>${a}</version><modules><module>..</module></modules>" <>
            "<properties><a>${b}</a><b>${a}</b></properties></project>"
      })

    assert Enum.map(project.modules, & &1.pom) == ["loop/pom.xml", "pom.xml"]
    assert module(project, "loop/pom.xml").version == nil

    assert [
             {"bad/pom.xml", _},
             {"gone/pom.xml", :enoent},
             {"pom.xml: ../up", :outside},
             {"pom.xml: /etc", :outside}
           ] = project.problems
  end

  test "values that grow without end are unknown" do
    doubled =
      for i <- 1..30, into: "", do: "<p#{i}>${p#{i - 1}}${p#{i - 1}}</p#{i}>"

    pom =
      "<project><artifactId>${p30}</artifactId><properties><p0>xx</p0>#{doubled}</properties></project>"

    assert [%{artifact: nil}] = load(%{"pom.xml" => pom}).modules
  end

  describe "profiles" do
    setup do
      default = "<activation><activeByDefault>true</activeByDefault></activation>"

      conditions =
        "<activation><jdk>[17,)</jdk><os><family>unix</family></os>" <>
          "<property><name>env</name><value>s3cret</value></property>" <>
          "<file><exists>x.txt</exists></file></activation>"

      profiles =
        profile("dev", default <> "<build><finalName>dev</finalName></build>") <>
          profile("prod", "<properties><v>9</v></properties><dependencies/>") <>
          profile("extra", conditions <> "<modules><module>extra</module></modules>")

      files = %{
        "pom.xml" =>
          root("<modules><module>core</module></modules><profiles>#{profiles}</profiles>"),
        "core/pom.xml" => child("core"),
        "extra/pom.xml" => child("extra", "<modules><module>deep</module></modules>"),
        "extra/deep/pom.xml" => child("deep", "", "<relativePath/>")
      }

      %{files: files}
    end

    test "are listed with their conditions, never their property's value", %{files: files} do
      assert [dev, extra, prod] = module(load(files), "core/pom.xml").profiles

      assert dev == %{
               id: "dev",
               declared_in: "pom.xml",
               activation: %{"default" => true},
               changes: ["build"],
               applied: true
             }

      assert extra.activation == %{
               "jdk" => "[17,)",
               "os" => "family unix",
               "property" => "env",
               "file" => "exists x.txt"
             }

      assert %{applied: false, changes: ["dependencies", "properties"], activation: a} = prod
      assert a == %{}
    end

    test "active by default apply unless another of the POM is asked for", %{files: files} do
      assert module(load(files), "core/pom.xml").final_name == "dev"

      core = module(load(files, profiles: ["prod"]), "core/pom.xml")
      assert core.final_name == "core-1"
      assert for(p <- core.profiles, p.applied, do: p.id) == ["prod"]
    end

    test "that are not applied name the modules only they add", %{files: files} do
      project = load(files)
      assert module(project, "core/pom.xml").only_in_profiles == []
      assert module(project, "extra/pom.xml").only_in_profiles == ["extra"]
      assert module(project, "extra/deep/pom.xml").only_in_profiles == ["extra"]
      assert "extra" in Enum.map(module(project, "extra/deep/pom.xml").profiles, & &1.id)

      project = load(files, profiles: ["extra"])
      assert module(project, "extra/deep/pom.xml").only_in_profiles == []
    end
  end

  property "paths never leave the project" do
    part = member_of(["..", ".", "", "a", "b"])

    check all(
            dir <- list_of(member_of(["a", "b"]), max_length: 3),
            parts <- list_of(part, max_length: 8)
          ) do
      case Project.inside(Enum.join(dir, "/"), Enum.join(parts, "/")) do
        :outside -> :ok
        path -> refute ".." in Path.split(path) or Path.type(path) == :absolute
      end
    end
  end

  describe "dependencies" do
    defp dependency(artifact, more),
      do:
        "<dependency><groupId>x</groupId><artifactId>#{artifact}</artifactId>#{more}</dependency>"

    defp managed(content),
      do: "<dependencyManagement><dependencies>#{content}</dependencies></dependencyManagement>"

    defp with_repository(files, repository) do
      load(files,
        repository: fn {_, artifact, _} ->
          with :error <- Map.fetch(repository, artifact), do: {:error, :missing}
        end
      )
    end

    defp external(artifact, content),
      do:
        "<project><groupId>x</groupId><artifactId>#{artifact}</artifactId>" <>
          "<version>1</version><packaging>pom</packaging>#{content}</project>"

    test "take what is missing from the parents and BOMs of the repository" do
      import_bom = "<version>${bom}</version><type>pom</type><scope>import</scope>"

      parent =
        external(
          "parent",
          "<properties><v>7</v><bom>1</bom></properties>" <>
            managed(
              dependency("a", "<version>${v}</version><scope>runtime</scope>") <>
                dependency("bom", import_bom)
            ) <> "<dependencies>#{dependency("b", "")}</dependencies>"
        )

      bom =
        external(
          "bom",
          "<properties><v>9</v></properties>" <>
            managed(
              dependency("a", "<version>0</version>") <>
                dependency("b", "<version>${v}</version>")
            )
        )

      files = %{
        "pom.xml" =>
          "<project><parent><groupId>x</groupId><artifactId>parent</artifactId><version>1</version>" <>
            "</parent><artifactId>app</artifactId><properties><v>8</v></properties><dependencies>" <>
            dependency("a", "") <>
            dependency("c", "<version>${nope}</version><optional>true</optional>") <>
            dependency("t", "<scope>test</scope>") <> "</dependencies></project>"
      }

      project = with_repository(files, %{"parent" => parent, "bom" => bom})
      # The POMs of the dependencies themselves are not there.
      assert project.problems == [{"x:a:8", :missing}, {"x:b:9", :missing}]
      assert project.repository == [{"x", "bom", "1"}, {"x", "parent", "1"}]
      [app] = project.modules

      # A property is the module's own, but in a BOM the BOM's.
      assert for(d <- app.dependencies, do: {d.artifact, d.version, d.scope, d.optional}) == [
               {"a", "8", "runtime", false},
               {"b", "9", "compile", false},
               {"c", nil, "compile", true}
             ]

      assert for(d <- app.managed, do: {d.artifact, d.version}) |> Enum.sort() ==
               [{"a", "8"}, {"b", "9"}]

      project = with_repository(files, %{"parent" => parent})
      assert {"x:bom:1", :missing} in project.problems
      assert %{version: nil} = Enum.find(hd(project.modules).dependencies, &(&1.artifact == "b"))
    end

    test "of a profile that is not applied name it" do
      pom =
        external(
          "app",
          "<dependencies>#{dependency("a", "<version>1</version>")}</dependencies><profiles>" <>
            profile(
              "p",
              "<dependencies>#{dependency("b", "<version>2</version>")}</dependencies>"
            ) <>
            "</profiles>"
        )

      files = %{"pom.xml" => String.replace(pom, "<packaging>pom</packaging>", "")}

      profiles = fn project ->
        for d <- hd(project.modules).dependencies, do: {d.artifact, d.profiles}
      end

      assert profiles.(load(files)) == [{"a", []}, {"b", ["p"]}]
      assert profiles.(load(files, profiles: ["p"])) == [{"a", []}, {"b", []}]
    end

    test "survive BOMs and parents that name each other" do
      import_bom = "<version>1</version><type>pom</type><scope>import</scope>"
      bom = fn name, other -> external(name, managed(dependency(other, import_bom))) end

      files = %{
        "pom.xml" =>
          "<project><groupId>x</groupId><artifactId>app</artifactId><version>1</version>" <>
            managed(dependency("one", import_bom)) <> "</project>"
      }

      project =
        with_repository(files, %{"one" => bom.("one", "two"), "two" => bom.("two", "one")})

      assert [%{dependencies: [], managed: []}] = project.modules
    end
  end

  describe "what dependencies need in turn" do
    # `libraries` maps `artifact:version` to the content of its POM.
    defp resolved(content, libraries) do
      pom =
        "<project><groupId>x</groupId><artifactId>app</artifactId><version>1</version>#{content}</project>"

      repository = fn {group, artifact, version} ->
        case libraries["#{artifact}:#{version}"] do
          nil ->
            {:error, :missing}

          content ->
            {:ok,
             "<project><groupId>#{group}</groupId><artifactId>#{artifact}</artifactId>" <>
               "<version>#{version}</version>#{content}</project>"}
        end
      end

      [app] = load(%{"pom.xml" => pom}, repository: repository).modules
      app.resolved
    end

    defp needs(list), do: "<dependencies>#{list}</dependencies>"

    defp dep(artifact, version, more \\ ""),
      do: dependency(artifact, "<version>#{version}</version>#{more}")

    defp short(nodes), do: for(n <- nodes, do: {elem(n.key, 1), n.version, n.scope})

    test "takes the nearest version, and of the equally near the first" do
      libraries = %{
        "a:1" => needs(dep("deep", 1)),
        "b:1" => needs(dep("deep", 2) <> dep("c", 2) <> dep("only-b", 1)),
        "c:1" => "",
        "c:2" => needs(dep("only-c2", 1)),
        "deep:1" => "",
        "deep:2" => needs(dep("only-deep2", 1)),
        "only-b:1" => needs(dep("a", 9))
      }

      nodes = resolved(needs(dep("b", 1) <> dep("a", 1) <> dep("c", 1)), libraries)

      assert short(nodes) == [
               {"a", "1", "compile"},
               {"b", "1", "compile"},
               {"c", "1", "compile"},
               {"deep", "2", "compile"},
               {"only-b", "1", "compile"},
               {"only-deep2", "1", "compile"}
             ]

      b = Enum.find(nodes, &(elem(&1.key, 1) == "b"))
      assert b.declared == [{"x", "b", "jar", nil}]

      assert for({key, scope} <- b.needs, do: {elem(key, 1), scope}) ==
               [{"c", "compile"}, {"deep", "compile"}, {"only-b", "compile"}]
    end

    test "leaves out what is optional, provided, for tests or excluded" do
      exclusion = fn artifact ->
        "<exclusions><exclusion><groupId>x</groupId><artifactId>#{artifact}</artifactId>" <>
          "</exclusion></exclusions>"
      end

      libraries = %{
        "a:1" =>
          needs(
            dep("o", 1, "<optional>true</optional>") <>
              dep("p", 1, "<scope>provided</scope>") <>
              dep("t", 1, "<scope>test</scope>") <> dep("b", 1)
          ),
        "b:1" => needs(dep("bad", 1) <> dep("good", 1))
      }

      assert short(resolved(needs(dep("a", 1, exclusion.("bad"))), libraries)) ==
               [{"a", "1", "compile"}, {"b", "1", "compile"}, {"good", "1", "compile"}]

      assert short(resolved(needs(dep("a", 1, exclusion.("*"))), libraries)) ==
               [{"a", "1", "compile"}]
    end

    test "is managed by the module, but not by its profiles' names" do
      libraries = %{
        "a:1" => needs(dep("b", 1)),
        "b:2" => profiles(profile("p", needs(dep("c", 1))))
      }

      content = managed(dep("b", 2)) <> needs(dep("a", 1)) <> profiles(profile("p", ""))
      assert short(resolved(content, libraries)) == [{"a", "1", "compile"}, {"b", "2", "compile"}]
    end

    test "has the widest scope of all ways, but that of the module if it declares it" do
      libraries = %{
        "r:1" => needs(dep("both", 1) <> dep("late", 1) <> dep("own", 1)),
        "p:1" => needs(dep("both", 1) <> dep("given", 1)),
        "t:1" => needs(dep("late", 2) <> dep("tests", 1)),
        "w:1" => needs(dep("inside", 1))
      }

      content =
        needs(
          dep("t", 1, "<scope>test</scope>") <>
            dep("p", 1, "<scope>provided</scope>") <>
            dep("r", 1, "<scope>runtime</scope>") <>
            dep("own", 1, "<scope>test</scope>") <> dep("w", 1, "<type>war</type>")
        )

      # `late` has the version that the test dependency brings, being first.
      assert short(resolved(content, libraries)) == [
               {"both", "1", "runtime"},
               {"given", "1", "provided"},
               {"late", "2", "runtime"},
               {"p", "1", "provided"},
               {"r", "1", "runtime"},
               {"w", "1", "compile"}
             ]
    end

    test "follows relocations and circles, and inherits licenses" do
      parent =
        "<parent><groupId>x</groupId><artifactId>parent</artifactId><version>1</version></parent>"

      libraries = %{
        "old:1" =>
          "<distributionManagement><relocation><artifactId>new</artifactId></relocation>" <>
            "</distributionManagement>",
        "new:1" => parent <> needs(dep("app", 1) <> dep("back", 1) <> dep("range", "[1,2)")),
        "back:1" => needs(dep("new", 1)),
        "parent:1" =>
          "<licenses><license><name>MIT</name></license><license><url>u</url></license></licenses>"
      }

      assert [back, new, range] = resolved(needs(dep("old", 1)), libraries)
      assert {new.version, new.declared} == {"1", [{"x", "old", "jar", nil}]}
      assert new.licenses == [%{name: "MIT", url: nil}, %{name: nil, url: "u"}]
      assert back.needs == [{new.key, "compile"}]
      assert {range.version, range.licenses} == {nil, []}
    end
  end
end

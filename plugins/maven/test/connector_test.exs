# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapMavenAnalyzer.ConnectorTest do
  use ExUnit.Case, async: true

  import SdmapMavenAnalyzer.TestHelper

  alias SdmapMavenAnalyzer.Connector

  @moduletag :tmp_dir

  setup %{tmp_dir: dir} do
    write_project(dir)
    :ok
  end

  defp parts(acquisition),
    do: for(p <- acquisition.parts, do: {p.name, p.type, Enum.map(p.items, & &1.origin)})

  defp part(acquisition, name), do: acquisition |> parts() |> List.keyfind(name, 0)

  test "delivers the POMs and the artifact of each module", %{tmp_dir: dir} do
    assert {:ok, acquisition} = Connector.acquire(source(dir))
    assert acquisition.diagnostics == []

    assert Enum.map(acquisition.items, & &1.key) ==
             ~w(modules.json api/pom.xml batch/pom.xml core/pom.xml pom.xml web/pom.xml)

    assert parts(acquisition) == [
             {"api", "jar", ["shop/api/target/api-1.jar"]},
             {"batch", "maven", []},
             {"core", "maven", []},
             {"web", "jar", ["shop/web/target/ROOT.war"]}
           ]

    assert [%{content: {:binary, json}} | _] = acquisition.items

    assert JSON.decode!(json) == %{
             "profiles" => [],
             "parts" => for(m <- ~w(api batch core web), into: %{}, do: {m <> "/pom.xml", m})
           }
  end

  test "finds an artifact with another name by its pom.properties", %{tmp_dir: dir} do
    write(dir, "core/target/core-1-sources.jar", jar("core"))
    write(dir, "core/target/api.jar", jar("api"))
    write(dir, "core/target/old.jar", jar("core", "0"))
    write(dir, "core/target/broken.jar", "no JAR")
    write(dir, "core/target/renamed.jar", jar("core"))
    {:ok, acquisition} = Connector.acquire(source(dir))
    assert part(acquisition, "core") == {"core", "jar", ["shop/core/target/renamed.jar"]}

    write(dir, "core/target/second.jar", jar("core"))
    {:ok, acquisition} = Connector.acquire(source(dir))
    assert part(acquisition, "core") == {"core", "maven", []}
    assert [%{code: :ambiguous_artifact, message: message}] = acquisition.diagnostics
    assert message =~ "core/target/renamed.jar, core/target/second.jar"
  end

  test "modules with the same artifactId get names of their own", %{tmp_dir: dir} do
    write(dir, "core/pom.xml", module_pom("api", "<groupId>other</groupId>"))
    {:ok, acquisition} = Connector.acquire(source(dir))
    names = Enum.map(acquisition.parts, & &1.name)
    assert ["api-" <> _, "batch", "api-" <> _, "web"] = names
    assert Enum.uniq(names) == names
  end

  test "reads nothing outside the project and follows no symbolic link", %{tmp_dir: dir} do
    File.mkdir_p!(Path.join(dir, "outside"))
    File.write!(Path.join(dir, "outside/pom.xml"), module_pom("outside"))
    File.write!(Path.join(dir, "outside/api-1.jar"), "outside")
    File.rm_rf!(Path.join(dir, "shop/api/target"))
    File.ln_s!(Path.join(dir, "outside"), Path.join(dir, "shop/api/target"))
    File.rm_rf!(Path.join(dir, "shop/core"))
    File.ln_s!(Path.join(dir, "outside"), Path.join(dir, "shop/core"))

    write(
      dir,
      "web/pom.xml",
      module_pom("web", "<build><directory>${basedir}/../../outside</directory></build>")
    )

    {:ok, acquisition} = Connector.acquire(source(dir))
    assert part(acquisition, "api") == {"api", "maven", []}
    assert part(acquisition, "web") == {"web", "maven", []}
    assert part(acquisition, "outside") == nil
    assert [%{code: :unreadable_pom, message: message}] = acquisition.diagnostics
    assert message =~ "core/pom.xml is left out: it is or lies behind a symbolic link"
  end

  test "applies the profiles asked for and warns about unknown ones", %{tmp_dir: dir} do
    options = %{"profiles" => ["nope", "nightly"]}
    {:ok, acquisition} = Connector.acquire(source(dir, options))
    assert [%{code: :unknown_profile, message: message}] = acquisition.diagnostics
    assert message =~ "nope"
    assert [%{content: {:binary, json}} | _] = acquisition.items
    assert JSON.decode!(json)["profiles"] == ["nightly", "nope"]
  end

  test "checks the pinned revision, which covers the artifacts", %{tmp_dir: dir} do
    {:ok, acquisition} = Connector.acquire(source(dir))
    pinned = source(dir, %{}, mode: :pinned, revision: SdmapSdk.Connector.revision(acquisition))
    assert {:ok, ^acquisition} = Connector.acquire(pinned)

    write(dir, "api/target/api-1.jar", "changed")
    assert {:error, %{code: :revision_mismatch}} = Connector.acquire(pinned)
  end

  test "a folder without a POM is an error", %{tmp_dir: dir} do
    File.rm!(Path.join(dir, "shop/pom.xml"))
    assert {:error, %{code: :not_a_maven_project}} = Connector.acquire(source(dir))
  end

  test "validates its options" do
    assert Connector.validate_options(%{"path" => ".", "profiles" => ["dev"]}) == :ok
    assert Connector.validate_options(%{}) == {:error, [{"", "is missing the member path"}]}

    assert Connector.validate_options(%{
             "path" => "../x",
             "profiles" => [""],
             "repository" => "",
             "x" => 1
           }) ==
             {:error,
              [
                {"/path", "must be a relative path without .. segments"},
                {"/profiles", "must be a list of non-empty strings"},
                {"/repository", "must be a non-empty string"},
                {"/x", "is not an option of the maven connector"}
              ]}
  end

  describe "the local repository" do
    setup %{tmp_dir: dir} do
      parent = "<parent><groupId>org.x</groupId><artifactId>base</artifactId>"
      pom = Path.join(dir, "shop/pom.xml")
      parent = parent <> "<version>2</version></parent>"
      File.write!(pom, String.replace(File.read!(pom), "<project>", "<project>" <> parent))
      :ok
    end

    test "delivers the parents outside the project", %{tmp_dir: dir} do
      write_repository(dir, "org.x", "base", "2", "<packaging>pom</packaging>")
      assert {:ok, acquisition} = Connector.acquire(source(dir))
      assert acquisition.diagnostics == []
      item = Enum.find(acquisition.items, &(&1.key == "repository:org.x:base:2"))
      assert item.origin == "m2/org/x/base/2/base-2.pom"

      pinned = source(dir, %{}, mode: :pinned, revision: SdmapSdk.Connector.revision(acquisition))
      write_repository(dir, "org.x", "base", "2", "<packaging>pom</packaging><name>b</name>")
      assert {:error, %{code: :revision_mismatch}} = Connector.acquire(pinned)
    end

    test "a POM that is missing is a warning", %{tmp_dir: dir} do
      assert {:ok, acquisition} = Connector.acquire(source(dir))
      assert length(acquisition.parts) == 4
      assert [%{code: :missing_pom, message: message}] = acquisition.diagnostics
      assert message =~ "repository m2 does not have the POMs org.x:base:2"
    end

    test "is not left, by coordinates or symbolic links", %{tmp_dir: dir} do
      write_repository(dir, "org.x", "base", "2", "<packaging>pom</packaging>")
      File.rename!(Path.join(dir, "m2/org"), Path.join(dir, "elsewhere"))
      File.ln_s!(Path.join(dir, "elsewhere"), Path.join(dir, "m2/org"))
      assert {:ok, acquisition} = Connector.acquire(source(dir))
      assert [%{code: :unreadable_pom}] = acquisition.diagnostics
      refute Enum.any?(acquisition.items, &(&1.key =~ "repository:"))

      pom = Path.join(dir, "shop/pom.xml")
      File.write!(pom, String.replace(File.read!(pom), "org.x", "../../elsewhere/x"))
      assert {:ok, acquisition} = Connector.acquire(source(dir))
      assert [%{code: :unreadable_pom}] = acquisition.diagnostics
      refute Enum.any?(acquisition.items, &(&1.key =~ "repository:"))
    end
  end

  describe "detect/1" do
    test "finds the Maven project of a folder, named by its artifact", %{tmp_dir: dir} do
      assert Connector.detect(Path.join(dir, "shop")) ==
               {:ok, %{name: "shop", options: %{"path" => "."}}}
    end

    test "finds nothing without pom.xml, in a POM it cannot read or through a link",
         %{tmp_dir: dir} do
      assert Connector.detect(dir) == :none

      File.mkdir_p!(Path.join(dir, "broken"))
      File.write!(Path.join(dir, "broken/pom.xml"), "<project>")
      assert Connector.detect(Path.join(dir, "broken")) == :none

      File.mkdir_p!(Path.join(dir, "linked"))
      File.ln_s!(Path.join(dir, "shop/pom.xml"), Path.join(dir, "linked/pom.xml"))
      assert Connector.detect(Path.join(dir, "linked")) == :none
    end
  end
end

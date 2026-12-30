# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJavaArchive.OthersTest do
  use ExUnit.Case, async: true

  alias SdmapJavaArchive.Others
  alias SdmapSdk.Element

  defp class(source, key), do: Element.new("unit", source, key, name: key)

  defp artifact(source, layout) do
    Element.new("artifact", source, "artifact", name: source, attributes: %{"layout" => layout})
  end

  defp jar(files) do
    {:ok, {_, bytes}} = :zip.create(~c"a.jar", for({n, c} <- files, do: {~c"#{n}", c}), [:memory])
    bytes
  end

  test "classes of any JAR are read, and each JAR is opened once for all processes" do
    test = self()

    jars = %{
      "app" => jar([{"BOOT-INF/classes/a/App.class", "app"}]),
      "core" => jar([{"a/Core.class", "core"}, {"a/More.class", "more"}]),
      "broken" => "no JAR"
    }

    read = fn source, "artifact" ->
      send(test, {:opened, source})
      {:ok, jars[source]}
    end

    artifacts = [
      artifact("app", "spring-boot"),
      artifact("core", "jar"),
      artifact("broken", "jar"),
      artifact("ear", "ear")
    ]

    Others.with_reader(artifacts, read, fn others ->
      assert others.(class("app", "a.App")) == {:ok, "app"}

      for name <- ~w(Core More Core) do
        text = String.downcase(name)
        task = Task.async(fn -> others.(class("core", "a." <> name)) end)
        assert Task.await(task) == {:ok, text}
      end

      assert {:error, :missing} = others.(class("core", "a.None"))
      assert {:error, _} = others.(class("broken", "a.None"))
      assert {:error, _} = others.(class("ear", "a.None"))
      assert {:error, _} = others.(class("no artifact", "a.None"))

      own = Others.beside(others, "app", fn _class -> :own end)
      assert own.(class("app", "a.App")) == :own
      assert own.(class("core", "a.Core")) == {:ok, "core"}
    end)

    for source <- ~w(app core broken) do
      assert_received {:opened, ^source}
      refute_received {:opened, ^source}
    end
  end
end

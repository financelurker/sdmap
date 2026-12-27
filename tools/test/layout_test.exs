# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapTools.LayoutTest do
  use ExUnit.Case, async: true

  alias SdmapTools.Layout

  test "vendored files are those inside a vendor folder" do
    assert Layout.vendored?("plugins/webmap/priv/vendor/leaflet/leaflet.js")
    refute Layout.vendored?("plugins/webmap/priv/vendor")
    refute Layout.vendored?("core/lib/vendor.ex")
  end

  test "the CLI may depend on every plugin, other projects on none" do
    {:ok, cli} = Layout.allowed_deps("cli")
    assert Layout.dep_allowed?(cli, "plugins/jar")
    refute Layout.dep_allowed?(cli, "plugins/")
    assert Layout.dep_allowed?(cli, "libs/java_archive")
    refute Layout.dep_allowed?(cli, "libs/")
    {:ok, core} = Layout.allowed_deps("core")
    refute Layout.dep_allowed?(core, "plugins/jar")
    refute Layout.dep_allowed?(core, "libs/java_archive")
    assert Layout.dep_allowed?(core, "libs/reach")
    assert Layout.dep_allowed?(core, "libs/lifecycle")
  end

  test "lists libraries and plugins as projects" do
    projects = Layout.projects(Path.expand("..", File.cwd!()))
    assert "libs/java_archive" in projects
    assert "plugins/jar" in projects
    assert projects == Enum.sort(projects)
  end
end

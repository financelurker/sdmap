# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmTools.LayoutTest do
  use ExUnit.Case, async: true

  alias SdmTools.Layout

  test "vendored files are those inside a vendor folder" do
    assert Layout.vendored?("plugins/webmap/priv/vendor/leaflet/leaflet.js")
    refute Layout.vendored?("plugins/webmap/priv/vendor")
    refute Layout.vendored?("core/lib/vendor.ex")
  end

  test "the CLI may depend on every plugin, other projects on none" do
    {:ok, cli} = Layout.allowed_deps("cli")
    assert Layout.dep_allowed?(cli, "plugins/jar")
    refute Layout.dep_allowed?(cli, "plugins/")
    {:ok, core} = Layout.allowed_deps("core")
    refute Layout.dep_allowed?(core, "plugins/jar")
  end
end

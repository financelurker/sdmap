# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJavaArchive.EnhancedTest do
  use ExUnit.Case, async: true

  alias SdmapJavaArchive.Enhanced
  alias SdmapSdk.Element

  @eclipselink "org.eclipse.persistence.internal.weaving.PersistenceWeaved"
  @hibernate "org.hibernate.engine.spi.ManagedEntity"

  # Those of the methods, each with its line or none, that only load.
  defp loading(interface, methods) do
    class =
      Element.new("unit", "s", "p.Note", attributes: %{"interfaces" => ["p.Own", interface]})

    methods =
      for {name, line} <- methods do
        node = %{"kind" => "return"}
        node = if line, do: Map.put(node, "line", line), else: node
        flow = %{"nodes" => [%{"kind" => "initial"}, node]}
        Element.new("function", "s", "p.Note##{name}()V", attributes: %{"control_flow" => flow})
      end

    for m <- Enhanced.loading(class, methods), do: String.replace(m.key, ~r/.*#|\(.*/, "")
  end

  test "finds what EclipseLink and Hibernate add, but not what assigns" do
    added = [
      getText: 7,
      _persistence_get_text: nil,
      _persistence_checkFetched: nil,
      _persistence_set_text: nil
    ]

    assert loading(@eclipselink, added) == ~w(_persistence_get_text _persistence_checkFetched)

    added = [getText: 7, "$$_hibernate_read_text": nil, "$$_hibernate_write_text": nil]
    assert loading(@hibernate, added) == ["$$_hibernate_read_text"]
    # Names of the other provider.
    assert loading(@eclipselink, added) == []
  end

  test "a method of the application with such a name is none" do
    assert loading(@eclipselink, getText: 7, _persistence_get_text: 9) == []
    assert loading("p.Other", getText: 7, _persistence_get_text: nil) == []
  end

  test "without any line numbers in the class, none is known" do
    assert loading(@eclipselink, getText: nil, _persistence_get_text: nil) == []
  end
end

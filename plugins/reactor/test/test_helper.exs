# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

ExUnit.start()

defmodule SdmapReactor.TestHelper do
  @moduledoc false

  # What the jar analyzer finds in the pipeline app of its tests (its
  # golden file). Plugins do not depend on each other, so its result is
  # read from that file instead of computed.
  @golden Path.expand("../../jar/test/golden/pipeline-app.jsonl", __DIR__)

  @doc "An analyzer input with the elements of the pipeline app."
  def input do
    elements =
      for line <- String.split(File.read!(@golden), "\n", trim: true),
          %{"key" => key} = json <- [JSON.decode!(line)] do
        %SdmapSdk.Element{
          id: json["id"],
          type: json["type"],
          key: key,
          name: json["name"],
          source: json["source"],
          parent: json["parent"],
          layers: json["layers"],
          attributes: json["attributes"]
        }
      end

    %SdmapSdk.Analyzer.Input{
      sources: [],
      read: fn _source, _item -> {:error, :unknown_item} end,
      elements: elements,
      links: [],
      options: %{}
    }
  end
end

# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: Apache-2.0

defmodule SdmapSdk.Cli do
  @moduledoc """
  Helpers for the abstractions that the specification defines for the
  technology `cli` (`spec/docs/technologies/cli.md`), so that every analyzer
  that finds commands builds them the same way and arrives at the same ids.
  """

  alias SdmapSdk.Element
  alias SdmapSpec.Contract

  @doc """
  The operation of the command `words` of a program, such as
  `["db", "migrate"]`, in an artifact, with its `options`.

      iex> artifact = SdmapSdk.Element.new("artifact", "app", "tool.jar")
      iex> operation = SdmapSdk.Cli.operation(artifact, nil, "tool", ["db", "migrate"], [])
      iex> {operation.name, operation.attributes["cli"]["command"]}
      {"tool db migrate", ["db", "migrate"]}
  """
  @spec operation(Element.t(), String.t() | nil, String.t(), [String.t()], [map()]) ::
          Element.t()
  def operation(artifact, namespace, program, words, options) do
    address = Enum.join([program | words], " ")

    Element.new("operation", artifact.source, Contract.key("cli", namespace, address),
      name: address,
      parent: artifact.id,
      layers: ["cli"],
      attributes: %{
        "contract" => Contract.attribute("call", "cli", namespace, address),
        "shown_in" => "CLI",
        "cli" => %{"program" => program, "command" => words, "options" => options}
      }
    )
  end
end

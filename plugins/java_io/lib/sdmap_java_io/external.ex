# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJavaIo.External do
  @moduledoc """
  Analyzer `java_external`: names the calls of libraries whose effects are
  not known, such as those of a cloud storage or a payment provider.

      s3.deleteObject(bucket, name);   // line 204: calls `AmazonS3.deleteObject` (…); the effects are not known

  The note `external_call` is in the `diagnostics` of the method that calls:
  one text for all calls of one class of a library, at each of their lines.
  It is a fact about the code, not a problem of the run, so the run does not
  report it. The analyzer adds no element and no link.

  It runs after every analyzer that finds what code does: a call at which
  one of them found an access, a request or a message is known, and so is one that
  asks the same `URLConnection` for more of its answer.
  `SdmapJavaArchive.Outside` says which of the others count. The work grows
  with the calls.
  """

  @behaviour SdmapSdk.Analyzer

  alias SdmapJavaArchive.{Outside, Unreadable}
  alias SdmapSdk.{Analyzer.Contribution, Enrichment, Ui}

  @effects ~w(publishes reads reads_resource requests writes)

  @impl true
  def type, do: "java_external"

  @impl true
  def sdk_version, do: "0.1.0"

  @impl true
  def requires, do: ["jar"]

  @impl true
  def provides, do: ["function.diagnostics"]

  @doc "Reads the calls, and what the other analyzers found at them."
  @impl true
  def reads, do: ["function", "unit" | @effects]

  @doc "Applies if a method calls a library whose effects are not known."
  @impl true
  def applies?(input) do
    classes = classes(input)
    Enum.any?(input.elements, &(calls(&1, classes) != []))
  end

  @impl true
  def validate_options(options) do
    errors =
      for key <- options |> Map.keys() |> Enum.sort(),
          do: {"/" <> key, "is not an option of the java_external analyzer"}

    if errors == [], do: :ok, else: {:error, errors}
  end

  @impl true
  def analyze(input), do: Unreadable.analyze(input, &analyzed/1)

  defp analyzed(input) do
    classes = classes(input)

    known =
      input.links
      |> Enum.filter(&(&1.type in @effects))
      |> Enum.group_by(& &1.from, &Map.get(&1.attributes, "nodes", []))

    enrichments =
      for method <- input.elements,
          calls = calls(method, classes),
          known = known |> Map.get(method.id, []) |> List.flatten() |> MapSet.new(),
          answered = for({i, %{connection: c}} when c != nil <- calls, i in known, do: c),
          calls =
            for({i, call} <- calls, i not in known and call.connection not in answered, do: call),
          calls != [],
          do: Enrichment.new(method.id, attributes: %{"diagnostics" => notes(calls)})

    {:ok, %Contribution{enrichments: enrichments}}
  end

  # The names of the classes whose code the map has, and the ids of the source's own.
  defp classes(input) do
    units = Enum.filter(input.elements, &(&1.type == "unit"))

    %{
      names:
        for(u <- units, not is_map_key(u.attributes, "unread"), into: MapSet.new(), do: u.key),
      own: for(u <- units, not is_map_key(u.attributes, "origin"), into: MapSet.new(), do: u.id)
    }
  end

  # The calls of a method that leave the map and may do anything, each with its node.
  defp calls(
         %{
           type: "function",
           parent: parent,
           attributes: %{"control_flow" => %{"nodes" => nodes}}
         },
         classes
       )
       when is_list(nodes) do
    if parent in classes.own do
      for {%{"kind" => "call", "method" => key} = node, i} <- Enum.with_index(nodes),
          [class, method] <- [String.split(key, "#", parts: 2)],
          class not in classes.names,
          Outside.unknown?(key),
          do:
            {i,
             %{
               class: class,
               name: hd(String.split(method, "(")),
               line: node["line"],
               connection: if(class =~ "URLConnection", do: node["on"]["node"])
             }}
    else
      []
    end
  end

  defp calls(_element, _classes), do: []

  # One text for all calls of a class, so that the outputs show it once with all lines.
  defp notes(calls) do
    entries =
      for {class, calls} <- Enum.group_by(calls, & &1.class),
          calls = Enum.sort_by(calls, & &1.line),
          library = library(class),
          detail = detail(class, library, calls),
          call <- calls do
        Ui.diagnostic("external_call", type(),
          line: call.line,
          detail: detail,
          library: library
        )
      end

    Ui.diagnostics(entries)
  end

  # The package of a class, or the class itself if it is in none.
  defp library(class) do
    case class |> String.split(".") |> Enum.drop(-1) do
      [] -> class
      package -> Enum.join(package, ".")
    end
  end

  defp detail(class, library, calls) do
    name = class |> String.split([".", "$"]) |> List.last()
    names = calls |> Enum.map(&"`#{name}.#{&1.name}`") |> Enum.uniq() |> Enum.join(", ")
    of = if library == class, do: "", else: " (#{library})"
    "calls #{names}#{of}; the effects are not known"
  end
end

# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: Apache-2.0

defmodule SdmapSdk.Setup do
  @moduledoc """
  Helpers for the setup of an artifact (`spec/docs/data-model.md`,
  "Setup"): the code and configuration that build what the application
  runs on, gathered in one `component` per artifact (key `setup`) with one
  child per technology (key `setup <technology>`), and below them one
  `component` for each thing that the setup builds.

  Every analyzer that finds such a thing uses `things/5`, so that the
  shared components get the same ids whichever analyzer comes first, and
  a component is never created twice.
  """

  alias SdmapSdk.{Element, Link}

  @typedoc """
  A thing that the setup builds, as an analyzer found it:

    * `framework`: the analyzer's type
    * `key`: the component's key, unique among the analyzer's things, such
      as `grpc_java channel dns:///orders:443`
    * `name`: the component's name
    * `kind`: the kind that the technology defines, such as `channel`
    * `members`: the other members of the attribute `setup`, as the
      technology defines them (`nil` values are left out)
    * `resolved_from`: where configuration values came from, as for
      contracts (may be empty)
    * `methods`: the elements of the methods that build it (may be empty)
  """
  @type thing :: %{
          framework: String.t(),
          key: String.t(),
          name: String.t(),
          kind: String.t(),
          members: %{String.t() => term()},
          resolved_from: [map()],
          methods: [Element.t()]
        }

  @doc """
  The key of the setup of an artifact (`nil`) or of one technology.

      iex> SdmapSdk.Setup.key(nil)
      "setup"
      iex> SdmapSdk.Setup.key("grpc")
      "setup grpc"
  """
  @spec key(String.t() | nil) :: String.t()
  def key(nil), do: "setup"
  def key(technology), do: "setup " <> technology

  @doc """
  The components for `things` of one technology (`{technology, name}`,
  such as `{"grpc", "gRPC"}`) in an artifact, with their `represents`
  links, sorted.

  The setup of the artifact and of the technology come first if the map
  (`by_id`, the elements so far) does not have them yet. A thing that the
  map already has is not created again. Each thing represents the methods
  that build it, except a method that something already represents (in
  `existing`, the links of the map so far, or an earlier thing of the
  list, in the order given). No things give nothing.
  """
  @spec things(Element.t(), {String.t(), String.t()}, [thing()], %{String.t() => Element.t()}, [
          Link.t()
        ]) :: {[Element.t()], [Link.t()]}
  def things(_artifact, _technology, [], _by_id, _existing), do: {[], []}

  def things(artifact, {technology, name}, things, by_id, existing) do
    root =
      Element.new("component", artifact.source, key(nil),
        name: "Setup",
        parent: artifact.id,
        layers: ["setup"],
        attributes: %{"framework" => "sdmap"}
      )

    frame =
      Element.new("component", artifact.source, key(technology),
        name: name,
        parent: root.id,
        layers: ["setup"],
        attributes: %{"framework" => "sdmap", "setup" => %{"technology" => technology}}
      )

    represented = MapSet.new(for l <- existing, l.type == "represents", do: l.to)

    {components, links, _} =
      Enum.reduce(things, {[], [], represented}, fn thing, {elements, links, taken} ->
        component = component(artifact, frame, thing)

        methods =
          thing.methods
          |> Enum.uniq_by(& &1.id)
          |> Enum.sort_by(& &1.id)
          |> Enum.reject(&MapSet.member?(taken, &1.id))

        represents = for m <- methods, do: Link.new("represents", component.id, m.id)
        taken = Enum.reduce(methods, taken, &MapSet.put(&2, &1.id))
        {[component | elements], represents ++ links, taken}
      end)

    elements =
      ([root, frame] ++ components)
      |> Enum.reject(&Map.has_key?(by_id, &1.id))
      |> Enum.uniq_by(& &1.id)
      |> Enum.sort_by(& &1.id)

    {elements, links |> Enum.uniq_by(&Link.sort_key/1) |> Enum.sort_by(&Link.sort_key/1)}
  end

  defp component(artifact, frame, thing) do
    setup =
      for {k, v} <- Map.put(thing.members, "kind", thing.kind),
          v != nil,
          into: %{},
          do: {k, v}

    attributes =
      %{"framework" => thing.framework, "setup" => setup}
      |> then(fn a ->
        if thing.resolved_from == [],
          do: a,
          else: Map.put(a, "resolved_from", sort_resolved(thing.resolved_from))
      end)

    Element.new("component", artifact.source, thing.key,
      name: thing.name,
      parent: frame.id,
      layers: ["setup"],
      attributes: attributes
    )
  end

  defp sort_resolved(from) do
    from
    |> Enum.uniq()
    |> Enum.sort_by(&{&1["part"], &1["key"], &1["file"], &1["profile"]})
  end
end

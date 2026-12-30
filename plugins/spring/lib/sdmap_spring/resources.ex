# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapSpring.Resources do
  @moduledoc """
  Files and classpath resources that an artifact's methods read or write
  through Spring's `Resource`.

  A method reads a resource when it calls `getInputStream`,
  `getContentAsString`, `getContentAsByteArray` or `readableChannel` on
  it, and writes one with `getOutputStream` or `writableChannel`; it
  reads every resource of a pattern it passes to `getResources` of a
  `ResourcePatternResolver` or an application context. The location of
  the resource is what `SdmapJavaArchive.Addresses` reads of how the code
  makes it: `new ClassPathResource(path)`, `new FileSystemResource(path)`,
  `new PathResource(path)`, `ResourceLoader.getResource(location)`, a
  field with `@Value("classpath:…")` (or `file:`), a field or getter of a
  `@ConfigurationProperties` class (`SdmapSpring.CodeValues`), followed
  through the code (`SdmapJavaFlow.Texts`). Placeholders
  are resolved per profile with `SdmapSpringConfig.Values`.

  The location's prefix says where it is (`SdmapFiles.location/2`); without
  one, Spring's application context reads it from the classpath:

    * `file:` gives a `dataset` of the technology `file`, as the
      specification defines it (`SdmapFiles.contract/3`), and a `reads` or
      `writes` link to it;
    * `classpath:` and `classpath*:` give a `reads_resource` link to each
      of the artifact's resource files whose name matches
      (`SdmapFiles.resources/3`);
    * other locations (`https:`, `jar:`) are left out.

  The links carry the source `lines` of the calls, and `heuristic: true` where it is
  not sure that a resource file is the one read.
  A resource whose location is not known may hold anything (bytes, an
  upload, a stream), so it is left out without a warning.
  """

  alias SdmapJavaArchive.{Addresses, ClassFile}
  alias SdmapJavaFlow.Texts
  alias SdmapSdk.{Element, Link}
  alias SdmapSpring.{CodeValues, Java}
  alias SdmapSpringConfig.Values, as: ConfigValues

  @io "org.springframework.core.io."
  @resources for name <- ~w(Resource InputStreamSource WritableResource AbstractResource
                            AbstractFileResolvingResource ClassPathResource FileSystemResource
                            PathResource UrlResource FileUrlResource),
                 do: @io <> name
  @read ~w(getInputStream getContentAsString getContentAsByteArray readableChannel)
  @write ~w(getOutputStream writableChannel)
  @resolvers ~w(org.springframework.core.io.support.ResourcePatternResolver
                org.springframework.core.io.support.PathMatchingResourcePatternResolver
                org.springframework.context.ApplicationContext
                org.springframework.context.ConfigurableApplicationContext
                org.springframework.context.support.AbstractApplicationContext
                org.springframework.context.support.GenericApplicationContext
                org.springframework.web.context.WebApplicationContext)

  # Bytes that a class file using Spring's resources contains.
  @marker "org/springframework/core/io/"

  @typedoc "The datasets of files and the links of the methods to them and to resource files."
  @type result :: %{elements: [Element.t()], links: [Link.t()]}

  @doc """
  The files and resources that the methods of `classes` read and write.
  `resource_files` are the artifact's resource files, `values` its
  configuration, and `links` the links of the map so far, whose `calls`
  lead to the callers of a method.
  """
  @spec analyze(
          Java.t(),
          [Element.t()],
          CodeValues.context(),
          [Element.t()],
          ConfigValues.t()
        ) :: result()
  def analyze(java, classes, context, resource_files, values) do
    index =
      for {_source, artifact} <- java.artifacts,
          file <- SdmapFiles.resource_files(resource_files, artifact),
          into: %{},
          do: file

    calls =
      for class <- classes,
          {:ok, bytes} <- [context.read.(class)],
          :binary.match(bytes, @marker) != :nomatch,
          {:ok, parsed} <- [ClassFile.parse(bytes, addresses: targets())],
          methods = Map.new(Java.methods(java, class), &{&1.key, &1}),
          m <- parsed.methods,
          method = methods["#{class.key}##{m.name}#{m.descriptor}"],
          method != nil,
          site <- CodeValues.followed(context, method, m).addresses,
          {access, value} <- access(site),
          value != nil,
          do: {access, {method, Java.call_place(method, site), value}}

    read = &targets_of(&1, &2, context, values, index)

    uses =
      for {_access, place, at, {access, target, sources}} <-
            CodeValues.placed(context, calls, read),
          do: %{method: place, access: access, at: at, target: target, sources: sources}

    contribution(java.artifact, uses)
  end

  @doc "The methods whose calls are looked for, as class and method name."
  @spec targets() :: [{String.t(), String.t()}]
  def targets do
    Enum.sort(
      for(c <- @resources, name <- @read ++ @write, do: {c, name}) ++
        for(c <- @resolvers, do: {c, "getResources"})
    )
  end

  defp access(%{call: {_, "getResources", "(Ljava/lang/String;)" <> _}, arguments: [value]}),
    do: [{:read, value}]

  defp access(%{call: {_, name, _}, receiver: receiver}) when name in @read,
    do: [{:read, receiver}]

  defp access(%{call: {_, name, _}, receiver: receiver}) when name in @write,
    do: [{:write, receiver}]

  defp access(_site), do: []

  defp targets_of(access, traced, context, values, index) do
    for {resolved, sources} <-
          resolve(values, Addresses.render(traced, &CodeValues.field_text(context, &1))),
        target <- target(resolved, index),
        do: {access, target, sources}
  end

  defp resolve(values, text) do
    case ConfigValues.resolve(values, text) do
      {:ok, candidates} -> Enum.map(candidates, &{&1.value, &1.sources})
      {:error, _reason} -> [{text, []}]
    end
  end

  # What a location stands for: a file contract or the resource files it
  # reads; nothing if it is not known or elsewhere.
  defp target(location, index) do
    case SdmapFiles.location(location, :classpath) do
      {:file, path} -> file_target(path)
      {:classpath, name, package} -> resource_targets(index, name, package)
      :other -> []
    end
  end

  defp file_target(path) do
    case SdmapFiles.contract(path, :file, []) do
      nil -> []
      {address, patterns} -> [{:file, address, patterns}]
    end
  end

  defp resource_targets(index, name, package) do
    case SdmapFiles.resources(index, name, package) do
      {:ok, ids, sure?} -> for id <- ids, do: {:resource, id, sure?}
      :unresolved -> []
    end
  end

  defp contribution(artifact, uses) do
    datasets =
      for(%{target: {:file, address, patterns}} = u <- uses, do: {address, {patterns, u.sources}})
      |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
      |> Enum.sort()
      |> Enum.map(fn {address, found} ->
        patterns = Enum.flat_map(found, &elem(&1, 0))
        sources = Enum.flat_map(found, &elem(&1, 1))
        {address, SdmapFiles.dataset(artifact, address, patterns, sources)}
      end)

    ids = Map.new(datasets, fn {address, d} -> {address, d.id} end)

    links =
      uses
      |> Enum.flat_map(fn u ->
        case u.target do
          {:file, address, _} ->
            [{{link_type(u.access), u.method.id, ids[address]}, u}]

          {:resource, id, _sure?} when u.access == :read ->
            [{{"reads_resource", u.method.id, id}, u}]

          {:resource, _id, _sure?} ->
            []
        end
      end)
      |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
      |> Enum.sort()
      |> Enum.map(fn {{type, from, to}, [%{method: method} | _] = uses} ->
        places = Enum.map(uses, & &1.at)
        guess? = Enum.all?(uses, &match?({:resource, _, false}, &1.target))
        guess = if guess?, do: %{"heuristic" => true}, else: %{}
        Link.new(type, from, to, Texts.put_places(guess, places, method))
      end)

    %{elements: Enum.map(datasets, &elem(&1, 1)), links: links}
  end

  defp link_type(:read), do: "reads"
  defp link_type(:write), do: "writes"
end

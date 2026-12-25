# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapSpring.FileTriggers do
  @moduledoc """
  Folders where files arriving start code through Spring Integration's
  file inbound adapters, as `trigger` contracts of the technology `file`
  with `handles` links from the code they start.

  An adapter is found in three forms:

    * **Java DSL:** a method that calls
      `org.springframework.integration.file.dsl.Files.inboundAdapter`
      with the folder, and possibly `patternFilter("*.csv")`;
    * **`FileReadingMessageSource`:** a method that calls its
      `setDirectory` with the folder, and possibly creates a
      `SimplePatternFileListFilter("*.csv")`;
    * **XML:** an `<int-file:inbound-channel-adapter>` in a Spring XML
      file of the classpath, with `directory`, `channel` and
      `filename-pattern`.

  The folder is what `SdmapJavaArchive.Addresses` reads of how the code
  makes it (constants, `@Value` fields, `@ConfigurationProperties`
  getters, parameters through the callers); placeholders are resolved
  per profile with `SdmapSpringConfig.Values`. It becomes the trigger's
  address as for a dataset (`SdmapFiles.contract/3`), with the file name
  patterns as its `file.patterns`, so that a file that another system
  writes into that folder continues a chain to the code started here.

  The code started is found by the channel the adapter sends to (its
  `channel` attribute, `@InboundChannelAdapter` on the method, or a
  constant passed to `channel(…)` in the method): each method annotated
  `@ServiceActivator`, `@Transformer`, `@Splitter`, `@Router` or `@Filter`
  with that `inputChannel`. In the Java DSL, the lambdas and method
  references that the method creates are taken too, except those that
  configure the flow (whose parameters are types of
  `org.springframework.integration.dsl`, such as `e -> e.poller(…)`).
  These links are heuristic. An adapter whose folder has no constant part
  is left out.
  """

  alias SdmapJavaArchive.{Addresses, ClassFile}
  alias SdmapSdk.{Element, Link}
  alias SdmapSpring.{CodeValues, Java}
  alias SdmapSpringConfig.Values, as: ConfigValues

  @dsl_files "org.springframework.integration.file.dsl.Files"
  @adapter_spec "org.springframework.integration.file.dsl.FileInboundChannelAdapterSpec"
  @source "org.springframework.integration.file.FileReadingMessageSource"
  @pattern_filter "org.springframework.integration.file.filters.SimplePatternFileListFilter"
  @flows ~w(org.springframework.integration.dsl.IntegrationFlowDefinition
            org.springframework.integration.dsl.BaseIntegrationFlowDefinition
            org.springframework.integration.dsl.IntegrationFlowBuilder
            org.springframework.integration.dsl.IntegrationFlow)
  @annotation "org.springframework.integration.annotation."
  @inbound @annotation <> "InboundChannelAdapter"
  @endpoints for name <- ~w(ServiceActivator Transformer Splitter Router Filter),
                 do: @annotation <> name
  @file_ns "http://www.springframework.org/schema/integration/file"
  @dsl_types "Lorg/springframework/integration/dsl/"

  # Bytes that a class file using a file inbound adapter contains.
  @marker "org/springframework/integration/file/"

  @typedoc "The triggers and the `handles` links to them."
  @type result :: %{elements: [Element.t()], links: [Link.t()]}

  @typedoc "A file of the classpath: its path and content."
  @type file :: %{path: String.t(), content: binary()}

  @doc """
  The file triggers of the artifact: from the methods of `classes`, read
  with the context `code` (`SdmapSpring.CodeValues`), and from the Spring
  XML files among `files`, resolved with the configuration `values`.
  """
  @spec analyze(Java.t(), [Element.t()], CodeValues.context(), [file()], ConfigValues.t()) ::
          result()
  def analyze(java, classes, code, files, values) do
    handlers = channel_handlers(java, classes)

    adapters =
      code_adapters(java, classes, code, handlers) ++ xml_adapters(files, handlers)

    found =
      for adapter <- adapters,
          {text, sources} <- resolve(values, adapter.directory),
          {:file, path} <- [SdmapFiles.location(text, :file)],
          {address, patterns} <- [SdmapFiles.contract(path, :folder, adapter.patterns)],
          do: {address, patterns, sources, adapter.handlers}

    triggers =
      found
      |> Enum.group_by(&elem(&1, 0))
      |> Enum.sort()
      |> Enum.map(fn {address, group} ->
        SdmapFiles.trigger(
          java.artifact,
          address,
          Enum.flat_map(group, &elem(&1, 1)),
          Enum.flat_map(group, &elem(&1, 2))
        )
      end)

    ids = Map.new(triggers, &{&1.name, &1.id})

    links =
      for(
        {address, _, _, methods} <- found,
        method <- methods,
        do: Link.new("handles", method.id, ids[address], %{"heuristic" => true})
      )
      |> Enum.uniq_by(&Link.sort_key/1)
      |> Enum.sort_by(&Link.sort_key/1)

    %{elements: triggers, links: links}
  end

  ## Handlers by channel

  defp channel_handlers(java, classes) do
    for class <- classes,
        method <- Java.methods(java, class),
        type <- @endpoints,
        a <- Java.find(java, Java.annotations(method), type),
        channel = Java.string(a, "inputChannel"),
        channel != nil,
        reduce: %{} do
      acc -> Map.update(acc, channel, [method], &[method | &1])
    end
    |> Map.new(fn {channel, methods} -> {channel, Enum.uniq_by(methods, & &1.id)} end)
  end

  ## Adapters in code

  defp code_adapters(java, classes, code, handlers) do
    for class <- classes,
        {:ok, bytes} <- [code.read.(class)],
        :binary.match(bytes, @marker) != :nomatch,
        {:ok, parsed} <- [ClassFile.parse(bytes, addresses: targets())],
        methods = Map.new(Java.methods(java, class), &{&1.key, &1}),
        m <- parsed.methods,
        method = methods["#{class.key}##{m.name}#{m.descriptor}"],
        method != nil,
        directories = directories(CodeValues.followed(code, method, m)),
        directories != [],
        value <- directories,
        traced <- CodeValues.trace(code, method, value),
        do: %{
          directory: Addresses.render(traced, &CodeValues.field_text(code, &1)),
          patterns: patterns(m),
          handlers: code_handlers(java, method, m, handlers)
        }
  end

  defp targets do
    [
      {@dsl_files, "inboundAdapter"},
      {@source, "setDirectory"},
      {@adapter_spec, "patternFilter"},
      {@pattern_filter, "<init>"}
    ] ++ for(flow <- @flows, do: {flow, "channel"})
  end

  defp directories(m) do
    for %{call: {class, name, _}, arguments: [value | _]} <- m.addresses,
        {class, name} in [{@dsl_files, "inboundAdapter"}, {@source, "setDirectory"}],
        value != nil,
        do: value
  end

  defp patterns(m) do
    for %{call: {class, name, _}, arguments: [[{:text, pattern}] | _]} <- m.addresses,
        {class, name} in [{@adapter_spec, "patternFilter"}, {@pattern_filter, "<init>"}],
        uniq: true,
        do: pattern
  end

  defp channels(java, method, m) do
    annotated =
      for a <- Java.find(java, Java.annotations(method), @inbound),
          channel = Java.string(a, "channel") || Java.string(a, "value"),
          channel != nil,
          do: channel

    called =
      for %{call: {class, "channel", "(Ljava/lang/String;)" <> _}, arguments: [[{:text, c}]]} <-
            m.addresses,
          class in @flows,
          do: c

    Enum.uniq(annotated ++ called)
  end

  defp code_handlers(java, method, m, handlers) do
    by_channel = for c <- channels(java, method, m), h <- Map.get(handlers, c, []), do: h
    Enum.uniq_by(by_channel ++ lambdas(java, method), & &1.id)
  end

  # The lambda bodies and method references the method creates, except
  # those that configure the flow.
  defp lambdas(java, method) do
    nodes =
      case method.attributes["control_flow"] do
        %{"nodes" => nodes} when is_list(nodes) -> nodes
        _ -> []
      end

    for %{"kind" => "call", "lambda" => true, "method" => key} <- nodes,
        not String.contains?(key, @dsl_types),
        target = find_method(java, key),
        target != nil,
        uniq: true,
        do: target
  end

  defp find_method(java, key) do
    [class_key | _] = String.split(key, "#", parts: 2)

    with %{} = class <- java.classes[class_key] do
      Enum.find(Java.methods(java, class), &(&1.key == key))
    end
  end

  ## Adapters in XML

  defp xml_adapters(files, handlers) do
    for f <- files,
        String.ends_with?(String.downcase(f.path), ".xml"),
        {:ok, root} <- [SdmapXml.parse(f.content)],
        adapter <- find_adapters(root),
        directory = adapter.attrs["directory"],
        is_binary(directory),
        do: %{
          directory: directory,
          patterns: List.wrap(adapter.attrs["filename-pattern"]),
          handlers: Map.get(handlers, adapter.attrs["channel"] || adapter.attrs["id"], [])
        }
  end

  defp find_adapters(element) do
    own =
      if element.name == "inbound-channel-adapter" and element.ns == @file_ns,
        do: [element],
        else: []

    own ++ Enum.flat_map(element.children, &find_adapters/1)
  end

  defp resolve(values, text) do
    case ConfigValues.resolve(values, text) do
      {:ok, candidates} -> Enum.map(candidates, &{&1.value, &1.sources})
      {:error, _reason} -> [{text, []}]
    end
  end
end

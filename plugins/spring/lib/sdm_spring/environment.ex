# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmSpring.Environment do
  @moduledoc """
  What a Spring application requires from the environment it runs in:
  the specification's "Requirements on the environment", derived from
  the packaged configuration and the code, without recording any value.

  **Required keys.** A key is required in a profile if something reads it
  without a default and neither the profile nor `default` gives it a
  value. Readers are `@Value` expressions (on fields, methods and
  parameters), `@PropertySource` locations, placeholders in contract
  addresses that the analyzer could not resolve, the fields of a
  `@Validated` `@ConfigurationProperties` class marked `@NotNull`,
  `@NotBlank` or `@NotEmpty`, and placeholders in the configuration's own
  values. A placeholder followed into a value is followed further, so
  `url: jdbc:postgresql://${DB_HOST}/shop` requires `DB_HOST`.

  A required key `requires` its environment variable (Spring's relaxed
  binding, `env_name/1`) and `binds` the environment variable, the system
  property and the command-line argument of its name.

  **Secret keys** (`SdmSpec.ConfigValue.secret_key?/1`) are read only by
  their shape (`SdmSpring.ConfigValues.secret/3`). A value made only of
  placeholders delegates the key to their names: it `binds` their
  environment variables, the names count as secret keys that the
  configuration reads, and a placeholder default makes the key
  `packaged_default`. A value with other text is a packaged secret,
  reported by `packaged_secrets/1`.

  **Files.** `spring.config.import` locations with `file:` or
  `configtree:` (`optional:` makes the link optional), and
  `@PropertySource` locations with `file:` (optional with
  `ignoreResourceNotFound`), are `file` contracts.

  **Direct reads.** `System.getenv(name)` and `System.getProperty(name)`
  with a constant name are `requires` links from the method, found in the
  bytecode, so heuristic; `getProperty` with a default is optional.

  Contracts get the namespace of the profile's application name
  (`spring.application.name`); one contract per distinct namespace and
  address.
  """

  alias SdmJavaArchive.ClassFile
  alias SdmSdk.{Element, Link}
  alias SdmSpec.{ConfigValue, Contract}
  alias SdmSpring.{Beans, Config, ConfigValues, Java}

  @value "org.springframework.beans.factory.annotation.Value"
  @property_source "org.springframework.context.annotation.PropertySource"
  @property_sources "org.springframework.context.annotation.PropertySources"
  @validated "org.springframework.validation.annotation.Validated"
  @not_null for p <- ["jakarta", "javax"],
                c <- ["NotNull", "NotBlank", "NotEmpty"],
                do: "#{p}.validation.constraints.#{c}"
  @system "java.lang.System"
  @import "spring.config.import"

  @typedoc """
  A requirement before it becomes a link: from a configuration key or a
  code element, the link type, the contract's technology and address in a
  profile, and the link's and contract's facts.
  """
  @type need :: %{
          from: {:key, String.t()} | {:element, Element.t()},
          link: String.t(),
          technology: String.t(),
          address: String.t(),
          profile: String.t(),
          sources: [ConfigValues.source()],
          optional: boolean(),
          heuristic: boolean(),
          config_tree: boolean()
        }

  @typedoc """
  The requirements of an application: required keys with their profiles,
  secret keys (also delegated names), secret keys with a packaged default,
  what elements read, and the needs that become contracts and links.
  """
  @type t :: %{
          required: %{String.t() => [String.t()]},
          secret: MapSet.t(String.t()),
          packaged_default: MapSet.t(String.t()),
          reads: [{Element.t(), String.t()}],
          needs: [need()]
        }

  @doc """
  The requirements of the application made of `classes`, with its
  configuration `values`. `texts` are further `{element, text}` pairs
  that read placeholders (such as contract addresses that stayed
  unresolved); `read` gives a class's class file bytes.
  """
  @spec requirements(
          Java.t(),
          [Element.t()],
          ConfigValues.t(),
          [{Element.t(), String.t()}],
          (Element.t() -> {:ok, binary()} | {:error, term()})
        ) :: t()
  def requirements(java, classes, values, texts, read) do
    profiles = ConfigValues.profiles(values)
    sources = property_sources(java, classes)

    uses =
      value_uses(java, classes) ++ validated_uses(java, classes) ++ texts ++ file_uses(sources)

    secrets = ConfigValues.secrets(values)
    secret_keys = secrets |> Enum.map(&elem(&1, 0)) |> Enum.uniq()

    required =
      for p <- profiles,
          key <- required_in(values, p, uses, secret_keys),
          reduce: %{} do
        acc -> Map.update(acc, key, [p], &[p | &1])
      end
      |> Map.new(fn {key, ps} -> {key, ps |> Enum.uniq() |> Enum.sort()} end)

    delegations =
      for {key, p, {:placeholders, names, default?}, _file} <- secrets,
          do: {key, p, names, default?}

    delegated = for {_, _, names, _} <- delegations, name <- names, do: name

    %{
      required: required,
      secret: MapSet.new(secret_keys ++ delegated),
      packaged_default: MapSet.new(for {key, _, _, true} <- delegations, do: key),
      reads:
        for(
          {element, text} <- texts ++ file_uses(sources),
          key <- Config.placeholder_keys(text),
          uniq: true,
          do: {element, key}
        ),
      needs:
        key_needs(required) ++
          delegation_needs(delegations) ++
          import_needs(values, profiles) ++
          source_needs(values, profiles, sources) ++
          direct_needs(classes, profiles, read, java)
    }
  end

  @doc """
  The secret keys whose value is packaged in the artifact: neither empty
  nor made only of placeholders. `{key, file}`, sorted.
  """
  @spec packaged_secrets(ConfigValues.t()) :: [{String.t(), String.t()}]
  def packaged_secrets(values) do
    for {key, _profile, :literal, file} <- ConfigValues.secrets(values),
        uniq: true,
        do: {key, file}
  end

  @doc ~S"""
  The environment variable Spring Boot binds a key from: `.` and `[`
  become `_`, `]` and `-` are removed, letters are upper case.

      iex> SdmSpring.Environment.env_name("spring.datasource.url")
      "SPRING_DATASOURCE_URL"
      iex> SdmSpring.Environment.env_name("my.list[0].first-name")
      "MY_LIST_0_FIRSTNAME"
      iex> SdmSpring.Environment.env_name("DB_PASSWORD")
      "DB_PASSWORD"
  """
  @spec env_name(String.t()) :: String.t()
  def env_name(key) do
    key
    |> String.replace(["]", "-"], "")
    |> String.replace([".", "["], "_")
    |> String.upcase()
  end

  @doc """
  The `config_source` contracts and the `requires` and `binds` links of
  the requirements. `properties` maps keys to their `config_property`
  elements.
  """
  @spec contracts(Java.t(), t(), ConfigValues.t(), %{String.t() => Element.t()}) ::
          {[Element.t()], [Link.t()]}
  def contracts(java, requirements, values, properties) do
    namespaces = Map.new(ConfigValues.profiles(values), &{&1, namespace(values, &1)})

    resolved =
      for need <- requirements.needs,
          from = from_element(need.from, properties),
          from != nil do
        {ns, ns_sources} = namespaces[need.profile]
        Map.merge(need, %{from_element: from, namespace: ns, ns_sources: ns_sources})
      end

    groups = Enum.group_by(resolved, &{&1.technology, &1.namespace, &1.address})

    elements =
      Map.new(groups, fn {{technology, namespace, address} = key, group} ->
        {key, contract(java, requirements, group, {technology, namespace, address})}
      end)

    links =
      for {key, group} <- groups,
          {{type, from}, same} <- Enum.group_by(group, &{&1.link, &1.from_element.id}),
          do: link(type, from, elements[key].id, same)

    {elements |> Map.values() |> Enum.sort_by(& &1.key), Enum.uniq(links)}
  end

  ## Required keys

  defp required_in(values, profile, uses, secret_keys) do
    from_uses = Enum.flat_map(uses, fn {_element, text} -> missing(values, profile, text, []) end)

    from_config =
      Enum.flat_map(ConfigValues.effective(values, profile), fn {key, value} ->
        missing(values, profile, value, [key])
      end)

    from_secrets = Enum.flat_map(secret_keys, &placeholder(values, profile, &1, nil, []))
    Enum.uniq(from_uses ++ from_config ++ from_secrets)
  end

  # The keys that `text` reads without a value or default in the profile.
  defp missing(values, profile, text, seen) do
    case Config.next_placeholder(text) do
      :none ->
        []

      {:ok, _before, key, default, after_} ->
        placeholder(values, profile, key, default, seen) ++ missing(values, profile, after_, seen)
    end
  end

  defp placeholder(values, profile, key, default, seen) do
    cond do
      key == "" or key in seen ->
        []

      ConfigValue.secret_key?(key) ->
        secret(values, profile, key, default, seen)

      true ->
        case ConfigValues.lookup_value(values, profile, key) do
          {:ok, value} -> missing(values, profile, value, [key | seen])
          :error -> fallback(values, profile, key, default, seen)
        end
    end
  end

  # Only the shape of a secret value is used: the names it delegates to.
  defp secret(values, profile, key, default, seen) do
    case ConfigValues.secret(values, profile, key) do
      {:ok, {:placeholders, names, false}, _file} ->
        Enum.flat_map(names, &placeholder(values, profile, &1, nil, [key | seen]))

      {:ok, _shape, _file} ->
        []

      :error ->
        fallback(values, profile, key, default, seen)
    end
  end

  defp fallback(_values, _profile, key, nil, _seen), do: [key]
  defp fallback(values, profile, _key, default, seen), do: missing(values, profile, default, seen)

  ## What reads placeholders

  # `@Value` expressions of fields (read by the class), and of methods and
  # their parameters (read by the method).
  defp value_uses(java, classes) do
    for class <- classes,
        {element, annotations} <-
          for(f <- Map.get(class.attributes, "fields", []), do: {class, f["annotations"] || []}) ++
            method_annotations(java, class),
        a <- Java.find(java, annotations, @value),
        text <- Java.values(a, "value"),
        is_binary(text),
        do: {element, text}
  end

  defp method_annotations(java, class) do
    for m <- Java.methods(java, class),
        annotations <- [Java.annotations(m) | Map.get(m.attributes, "parameter_annotations", [])],
        do: {m, annotations}
  end

  # The constrained fields of a validated `@ConfigurationProperties` class.
  defp validated_uses(java, classes) do
    for class <- classes,
        prefix = Beans.properties_prefix(java, class),
        prefix != nil,
        Java.find(java, Java.annotations(class), @validated) != [],
        f <- Map.get(class.attributes, "fields", []),
        "static" not in Map.get(f, "access", []),
        Enum.any?(@not_null, &(Java.find(java, f["annotations"] || [], &1) != [])),
        do: {class, "${" <> Config.property_key(prefix, f["name"]) <> "}"}
  end

  ## Needs

  defp key_needs(required) do
    for {key, profiles} <- required,
        p <- profiles,
        {link, technology, address} <- [
          {"requires", "env", env_name(key)},
          {"binds", "env", env_name(key)},
          {"binds", "jvm_property", key},
          {"binds", "argument", key}
        ],
        do: need({:key, key}, link, technology, address, p)
  end

  defp delegation_needs(delegations) do
    for {key, p, names, _default?} <- delegations,
        name <- names,
        do: need({:key, key}, "binds", "env", env_name(name), p)
  end

  defp import_needs(values, profiles) do
    for p <- profiles,
        {:ok, text} <- [ConfigValues.lookup_value(values, p, @import)],
        location <- String.split(text, ","),
        {path, optional, tree} <- [location(String.trim(location))],
        do: file_need({:key, @import}, values, p, path, optional, tree)
  end

  defp source_needs(values, profiles, sources) do
    for {class, location, ignore?} <- sources,
        {path, optional, false} <- [location(location)],
        p <- profiles,
        do: file_need({:element, class}, values, p, path, optional or ignore?, false)
  end

  # `{path, optional, config_tree}` of a location outside the artifact,
  # or nil.
  defp location("optional:" <> rest) do
    case location(rest) do
      {path, _, tree} -> {path, true, tree}
      nil -> nil
    end
  end

  defp location("configtree:" <> path) when path != "", do: {path, false, true}
  defp location("file:" <> path) when path != "", do: {path, false, false}
  defp location(_other), do: nil

  defp file_need(from, values, profile, path, optional, tree) do
    {address, sources} =
      case ConfigValues.resolve_profile(values, profile, path) do
        {:ok, resolved, sources} -> {resolved, sources}
        {:error, _} -> {path, []}
      end

    %{
      need(from, "requires", "file", address, profile)
      | sources: sources,
        optional: optional,
        config_tree: tree
    }
  end

  # `@PropertySource` locations: `{class, location, ignoreResourceNotFound}`.
  defp property_sources(java, classes) do
    for class <- classes,
        annotations = Java.annotations(class),
        a <-
          Java.find(java, annotations, @property_source) ++
            for(
              c <- Java.find(java, annotations, @property_sources),
              nested <- Java.values(c, "value"),
              is_map(nested),
              do: nested
            ),
        location <- Java.values(a, "value"),
        is_binary(location),
        do: {class, String.trim(location), Java.values(a, "ignoreResourceNotFound") == [true]}
  end

  defp file_uses(sources), do: for({class, location, _} <- sources, do: {class, location})

  defp direct_needs(classes, profiles, read, java) do
    targets = [{@system, "getenv"}, {@system, "getProperty"}]

    for class <- classes,
        {:ok, bytes} <- [read.(class)],
        :binary.match(bytes, "java/lang/System") != :nomatch,
        {:ok, parsed} <- [ClassFile.parse(bytes)],
        methods = Map.new(Java.methods(java, class), &{&1.key, &1}),
        m <- parsed.methods,
        element = methods["#{class.key}##{m.name}#{m.descriptor}"],
        element != nil,
        %{call: {_, name, descriptor}, statement: [{:string, var} | _]} <-
          ClassFile.call_sites(m, targets),
        technology = if(name == "getenv", do: "env", else: "jvm_property"),
        String.starts_with?(descriptor, "(Ljava/lang/String;"),
        p <- profiles do
      %{
        need({:element, element}, "requires", technology, var, p)
        | heuristic: true,
          optional: descriptor == "(Ljava/lang/String;Ljava/lang/String;)Ljava/lang/String;"
      }
    end
  end

  defp need(from, link, technology, address, profile) do
    %{
      from: from,
      link: link,
      technology: technology,
      address: address,
      profile: profile,
      sources: [],
      optional: false,
      heuristic: false,
      config_tree: false
    }
  end

  ## Contracts and links

  defp namespace(values, profile) do
    case ConfigValues.resolve_profile(values, profile, "${spring.application.name}") do
      {:ok, name, sources} -> {Contract.namespace(String.trim(name)), sources}
      {:error, _} -> {nil, []}
    end
  end

  defp from_element({:key, key}, properties), do: properties[key]
  defp from_element({:element, element}, _properties), do: element

  defp contract(java, requirements, group, {technology, namespace, address}) do
    secret =
      Enum.any?(group, fn
        %{from: {:key, k}} -> MapSet.member?(requirements.secret, k)
        _ -> false
      end)

    member =
      if technology == "file",
        do:
          compact(%{
            "path" => address,
            "config_tree" => Enum.any?(group, & &1.config_tree) || nil
          }),
        else: %{"name" => address}

    resolved_from =
      for(n <- group, s <- n.ns_sources, do: from_source("namespace", s)) ++
        for n <- group, s <- n.sources, do: from_source("address", s)

    Element.new(
      "config_source",
      java.artifact.source,
      Contract.key(technology, namespace, address),
      name: technology <> " " <> address,
      parent: java.artifact.id,
      layers: ["config"],
      attributes:
        compact(%{
          "contract" => Contract.attribute("configuration", technology, namespace, address),
          technology => member,
          "secret" => secret || nil,
          "resolved_from" =>
            resolved_from
            |> Enum.uniq()
            |> Enum.sort_by(&{&1["part"], &1["key"], &1["file"], &1["profile"]})
        })
    )
  end

  defp from_source(part, s),
    do: %{"part" => part, "key" => s.key, "file" => s.file, "profile" => s.profile}

  # A link is optional or heuristic only if every need behind it is.
  defp link(type, from, to, needs) do
    attributes =
      compact(%{
        "optional" => Enum.all?(needs, & &1.optional) || nil,
        "heuristic" => Enum.all?(needs, & &1.heuristic) || nil
      })

    Link.new(type, from, to, attributes)
  end

  defp compact(map) do
    map |> Enum.reject(fn {_, v} -> is_nil(v) or v == [] end) |> Map.new()
  end
end

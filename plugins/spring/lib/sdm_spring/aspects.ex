# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmSpring.Aspects do
  @moduledoc """
  Spring's declarative transactions as cross-cutting behaviour (see the
  specification's "Cross-cutting behaviour"): an `intercepts` link from
  the framework interceptor `aspect spring transaction` (a `component` in
  the artifact's group `aspects`, see `SdmSdk.Aspect`) to each place where
  a transaction runs round a method.

  A transaction runs round a method of a bean when transactions are on
  and Spring's proxy reaches the method:

    * **On**: a class of the artifact is annotated with
      `@EnableTransactionManagement` (directly or through a composed
      annotation), or the artifact is a Spring Boot application that
      bundles `spring-tx`, whose auto-configuration switches them on,
      unless `@SpringBootApplication` or `@EnableAutoConfiguration`
      excludes `TransactionAutoConfiguration`, or
      `spring.autoconfigure.exclude` names it in every profile. A link
      gets `heuristic: true` if the switch is on a class with `@Profile`
      or a `@Conditional…` annotation. Annotations without the switch get
      the warning `aspect_not_enabled`, one per class.
    * **Proxy**: a class proxy (`proxyTargetClass = true`, or a Spring
      Boot application unless `spring.aop.proxy-target-class` is `false`
      in every profile) reaches the public methods, and from Spring 6 (by
      the version of a bundled Spring library) every method that is
      neither private nor static; never a final method, and nothing of a
      final class. A JDK proxy (otherwise) reaches the methods that an
      interface of the class declares. With `mode = ASPECTJ` the code is
      woven (`mechanism: weaving`): every public method, and an annotated
      method of any visibility, but no static one.
    * **Beans**: the classes with a Spring stereotype, the classes that
      Spring XML declares as beans, and the classes of the artifact that a
      `@Bean` method returns. Annotations on other classes are ignored:
      no proxy wraps them.

  Where the annotation stands, nearest first, as Spring looks it up: the
  method, the class or one of its super classes, the method as an
  interface or super class declares it, an interface. It may be Spring's
  `@Transactional`, `jakarta.transaction.Transactional` or
  `javax.transaction.Transactional`, directly or as a meta-annotation of
  an annotation of the artifact (such as `@ReadOnlyTx`).

  If every method that the proxy reaches is transactional through the
  class's own annotation, with the same settings, the link goes to the
  class (the coarsest place that holds for all of them); otherwise one
  link goes to each transactional method. The link's settings are the
  attribute `transaction`: `propagation`, `isolation` (lower case),
  `read_only`, `timeout`, `rollback_for`, `no_rollback_for` (class names,
  sorted) and `manager`, as far as the annotation sets them.

  A Spring Data repository of JPA is transactional without annotation:
  Spring's implementation (`SimpleJpaRepository`) runs its methods in
  read-only transactions, those that write (`save…`, `delete…`, `flush`)
  in writing ones. Of those, the inherited methods that the map holds
  (attribute `inherited`, see the `jar` analyzer) get a link with
  `implicit: true` in its settings. Methods that the repository declares
  itself are not transactional by default and get a link only through an
  annotation, on the method or on the repository (or an interface it
  extends), which also overrides the default of an inherited method.

  The interceptor runs `around` (`binding: annotation`); its `order`
  comes from `@EnableTransactionManagement(order = …)` and is left out
  otherwise.
  """

  alias SdmSdk.{Aspect, Diagnostic, Element, Link}
  alias SdmSpring.{Beans, Data, Java}
  alias SdmSpringConfig.Values, as: ConfigValues

  @spring_tx "org.springframework.transaction.annotation.Transactional"
  @jakarta_tx "jakarta.transaction.Transactional"
  @javax_tx "javax.transaction.Transactional"
  @enable_tx "org.springframework.transaction.annotation.EnableTransactionManagement"
  @auto_config "org.springframework.boot.autoconfigure.transaction.TransactionAutoConfiguration"
  @excluding [
    "org.springframework.boot.autoconfigure.SpringBootApplication",
    "org.springframework.boot.autoconfigure.EnableAutoConfiguration"
  ]
  @profile "org.springframework.context.annotation.Profile"
  @conditional_prefixes [
    "org.springframework.context.annotation.Conditional",
    "org.springframework.boot.autoconfigure.condition.Conditional"
  ]

  # The methods of SimpleJpaRepository that write, in transactions that
  # are not read-only; all its other methods are read-only.
  @writing ~w(save saveAll saveAndFlush saveAllAndFlush delete deleteById deleteAll
              deleteAllById deleteAllInBatch deleteInBatch deleteAllByIdInBatch flush)

  @typedoc "What the analysis adds to the map."
  @type result :: %{
          elements: [Element.t()],
          links: [Link.t()],
          diagnostics: [Diagnostic.t()]
        }

  @doc """
  The interceptor, links and warnings of the declarative transactions of
  the artifact's `classes`, with `values` the configuration of the
  application (for `spring.aop.proxy-target-class` and
  `spring.autoconfigure.exclude`).
  """
  @spec analyze(Java.t(), [Element.t()], ConfigValues.t()) :: result()
  def analyze(java, classes, values) do
    beans = bean_classes(java, classes)
    declared = Enum.filter(beans, &annotated?(java, &1))
    repositories = Enum.filter(classes, &Data.jpa_repository?(java, &1))

    case setup(java, classes, values) do
      _ when declared == [] and repositories == [] ->
        empty()

      nil ->
        %{empty() | diagnostics: Enum.map(declared, &not_enabled(java, &1))}

      setup ->
        links =
          Enum.flat_map(declared, &class_links(java, &1, setup)) ++
            Enum.flat_map(repositories, &repository_links(java, &1, setup))

        links(java, links)
    end
  end

  defp empty, do: %{elements: [], links: [], diagnostics: []}

  defp links(_java, []), do: empty()

  defp links(java, targets) do
    interceptors =
      Aspect.framework_interceptors(
        java.artifact,
        [
          %{framework: "spring", concern: "transaction", name: "Transactions", mechanism: "proxy"}
        ],
        java.by_id
      )

    from = Aspect.id(java.artifact, "spring", "transaction")

    links =
      targets
      |> Enum.map(fn {to, opts} -> Aspect.intercepts(from, to, opts) end)
      |> Enum.sort_by(&Link.sort_key/1)

    %{elements: interceptors, links: links, diagnostics: []}
  end

  ## Is it on, and how does it reach methods?

  # %{mechanism, proxy: :class | :jdk | :woven, order, heuristic, version}
  # or nil if transactions are off.
  defp setup(java, classes, values) do
    boot? = boot?(java, classes)
    version = spring_version(java)

    case enabling(java, classes) do
      {class, annotation} ->
        mode = Java.values(annotation, "mode") |> List.first()
        target_class = Java.values(annotation, "proxyTargetClass") == [true]

        %{
          proxy: proxy(mode, target_class, boot?, values),
          order: Java.values(annotation, "order") |> Enum.find(&is_integer/1),
          heuristic: conditional?(class),
          version: version
        }

      nil ->
        if boot? and bundles?(java, "spring-tx") and not excluded?(java, classes, values) do
          %{
            proxy: proxy(nil, false, true, values),
            order: nil,
            heuristic: false,
            version: version
          }
        end
    end
  end

  defp enabling(java, classes) do
    Enum.find_value(classes, fn class ->
      case Java.find(java, Java.annotations(class), @enable_tx) do
        [a | _] -> {class, a}
        [] -> nil
      end
    end)
  end

  defp proxy(%{"constant" => "ASPECTJ"}, _target_class, _boot?, _values), do: :woven
  defp proxy(_mode, true, _boot?, _values), do: :class

  defp proxy(_mode, false, true, values) do
    if every_profile?(values, "spring.aop.proxy-target-class", &(&1 == "false")),
      do: :jdk,
      else: :class
  end

  defp proxy(_mode, false, false, _values), do: :jdk

  defp boot?(java, classes) do
    java.artifact.attributes["layout"] == "spring-boot" or
      Enum.any?(classes, &("application" in Beans.stereotypes(java, &1)))
  end

  defp bundles?(java, artifact_id),
    do: Enum.any?(spring_libraries(java), fn {artifact, _version} -> artifact == artifact_id end)

  # The major version of Spring's core libraries (`spring-core`,
  # `spring-context`, `spring-tx` …, not Spring Boot's or Spring Data's),
  # the lowest if they differ, if any says it.
  defp spring_version(java) do
    java
    |> spring_libraries()
    |> Enum.filter(fn {artifact, _} ->
      artifact in ~w(spring-core spring-context spring-beans spring-aop spring-tx)
    end)
    |> Enum.map(fn {_, version} -> major(version) end)
    |> Enum.reject(&is_nil/1)
    |> Enum.min(fn -> nil end)
  end

  # The bundled Spring libraries as {artifact id, version}: from their
  # Maven coordinates (group `org.springframework`), or, without them, from
  # a file name `spring-<name>-<version>.jar`.
  defp spring_libraries(java) do
    for e <- Map.values(java.by_id),
        e.type == "library",
        lib = coordinates(e),
        lib != nil,
        do: lib
  end

  defp coordinates(%{attributes: %{"group" => "org.springframework", "artifact" => a} = attrs}),
    do: {a, attrs["version"]}

  defp coordinates(%{attributes: %{"group" => _}}), do: nil

  defp coordinates(%{attributes: attrs}) do
    case Regex.run(
           ~r/\A(spring-[a-z0-9-]+?)-(\d[\w.]*)\.jar\z/,
           Path.basename(attrs["path"] || "")
         ) do
      [_, artifact, version] -> {artifact, version}
      nil -> nil
    end
  end

  defp major(version) when is_binary(version) do
    case Integer.parse(version) do
      {n, _} -> n
      :error -> nil
    end
  end

  defp major(_version), do: nil

  defp excluded?(java, classes, values) do
    by_annotation =
      Enum.any?(classes, fn class ->
        for(
          type <- @excluding,
          a <- Java.find(java, Java.annotations(class), type),
          name <- Java.values(a, "exclude") ++ Java.values(a, "excludeName"),
          do: class_name(name)
        )
        |> Enum.member?(@auto_config)
      end)

    by_annotation or
      every_profile?(values, "spring.autoconfigure.exclude", fn v ->
        @auto_config in (v |> String.split(",") |> Enum.map(&String.trim/1))
      end)
  end

  defp class_name(%{"class" => name}), do: name
  defp class_name(name) when is_binary(name), do: name
  defp class_name(_other), do: nil

  # Whether the key has a value in every profile and each satisfies `pred`.
  defp every_profile?(values, key, pred) do
    case ConfigValues.value(values, key) do
      [] -> false
      candidates -> Enum.all?(candidates, &pred.(&1.value))
    end
  end

  defp conditional?(class) do
    Enum.any?(Java.annotations(class), fn a ->
      a["type"] == @profile or
        Enum.any?(@conditional_prefixes, &String.starts_with?(a["type"], &1))
    end)
  end

  ## Beans and their transactional methods

  defp bean_classes(java, classes) do
    produced =
      for class <- classes,
          m <- Java.methods(java, class),
          Beans.bean_method?(java, m),
          into: MapSet.new(),
          do: m.attributes["returns"]

    classes
    |> Enum.filter(fn class ->
      class.attributes["kind"] == "class" and
        (Beans.stereotypes(java, class) != [] or Map.has_key?(java.xml_beans, class.key) or
           MapSet.member?(produced, class.key))
    end)
  end

  defp annotated?(java, class) do
    Enum.any?(Java.hierarchy(java, class), fn c ->
      tx(java, Java.annotations(c)) != nil or
        Enum.any?(Java.methods(java, c), &(tx(java, Java.annotations(&1)) != nil))
    end)
  end

  # The settings of the first transactional annotation, or nil.
  defp tx(java, annotations) do
    Enum.find_value([@spring_tx, @jakarta_tx, @javax_tx], fn type ->
      case Java.find(java, annotations, type) do
        [a | _] -> settings(type, a)
        [] -> nil
      end
    end)
  end

  defp settings(@spring_tx, a) do
    %{
      "propagation" => constant(a, "propagation"),
      "isolation" => constant(a, "isolation"),
      "read_only" => a |> Java.values("readOnly") |> List.first(),
      "timeout" => a |> Java.values("timeout") |> Enum.find(&is_integer/1),
      "rollback_for" => classes(a, "rollbackFor") ++ strings(a, "rollbackForClassName"),
      "no_rollback_for" => classes(a, "noRollbackFor") ++ strings(a, "noRollbackForClassName"),
      "manager" => Java.string(a, "transactionManager") || Java.string(a, "value")
    }
    |> compact()
  end

  defp settings(_jakarta_or_javax, a) do
    %{
      "propagation" => constant(a, "value"),
      "rollback_for" => classes(a, "rollbackOn"),
      "no_rollback_for" => classes(a, "dontRollbackOn")
    }
    |> compact()
  end

  defp constant(a, name) do
    case Java.values(a, name) do
      [%{"constant" => c} | _] when is_binary(c) -> String.downcase(c)
      _ -> nil
    end
  end

  defp classes(a, name),
    do: a |> Java.values(name) |> Enum.map(&class_name/1) |> Enum.filter(&is_binary/1)

  defp strings(a, name), do: a |> Java.values(name) |> Enum.filter(&is_binary/1)

  defp compact(map) do
    for {k, v} <- map, v != nil, v != [], into: %{} do
      {k, if(is_list(v), do: v |> Enum.uniq() |> Enum.sort(), else: v)}
    end
  end

  # The links for a bean: to the class if every method the proxy reaches
  # is transactional by the class's own annotation alike, else to each
  # transactional method.
  defp class_links(java, class, setup) do
    own = tx(java, Java.annotations(class))

    found =
      for m <- Java.methods(java, class),
          reachable?(java, class, m, setup),
          do: {m, effective(java, class, m)}

    uniform? =
      own != nil and found != [] and
        Enum.all?(found, fn {m, s} -> s == own and tx(java, Java.annotations(m)) in [nil, own] end)

    if uniform? do
      [{class.id, options(own, setup)}]
    else
      for {m, s} <- found, s != nil, do: {m.id, options(s, setup)}
    end
  end

  # The settings that hold for a method, nearest first: the method, its
  # class and super classes, the method in an interface or super class,
  # an interface.
  defp effective(java, class, method) do
    signature = Java.signature(method)
    hierarchy = Java.hierarchy(java, class)
    supers = Java.super_classes(java, class)
    interfaces = Enum.filter(hierarchy, &(&1.attributes["kind"] == "interface"))

    tx(java, Java.annotations(method)) ||
      Enum.find_value(supers, &tx(java, Java.annotations(&1))) ||
      Enum.find_value(tl(hierarchy), fn c ->
        case Enum.find(Java.methods(java, c), &(Java.signature(&1) == signature)) do
          nil -> nil
          m -> tx(java, Java.annotations(m))
        end
      end) ||
      Enum.find_value(interfaces, &tx(java, Java.annotations(&1)))
  end

  defp reachable?(java, class, method, setup) do
    access = method.attributes["access"] || []

    cond do
      String.starts_with?(Java.method_name(method), "<") -> false
      "static" in access or "abstract" in access -> false
      true -> reaches?(setup.proxy, java, class, method, access, setup.version)
    end
  end

  # AspectJ weaves an annotated method of any visibility, and the public
  # methods of an annotated class.
  defp reaches?(:woven, java, _class, method, access, _version),
    do: "public" in access or tx(java, Java.annotations(method)) != nil

  defp reaches?(:jdk, java, class, method, access, _version),
    do: "private" not in access and declared_by_interface?(java, class, method)

  defp reaches?(:class, _java, class, _method, access, version) do
    cond do
      "private" in access -> false
      "final" in access or "final" in (class.attributes["access"] || []) -> false
      "public" in access -> true
      true -> (version || 0) >= 6
    end
  end

  defp declared_by_interface?(java, class, method) do
    signature = Java.signature(method)

    java
    |> Java.hierarchy(class)
    |> Enum.filter(&(&1.attributes["kind"] == "interface"))
    |> Enum.any?(fn i -> Enum.any?(Java.methods(java, i), &(Java.signature(&1) == signature)) end)
  end

  defp options(settings, setup) do
    [
      phase: "around",
      mechanism: if(setup.proxy == :woven, do: "weaving", else: "proxy"),
      binding: "annotation"
    ] ++
      if(setup.order, do: [order: setup.order], else: []) ++
      if(setup.heuristic, do: [heuristic: true], else: []) ++
      if(settings == %{}, do: [], else: [settings: %{"transaction" => settings}])
  end

  ## Spring Data

  # A repository's methods: the settings of an annotation on the method or
  # on the repository (or an interface it extends), else, for a method it
  # inherits from Spring Data, those of SimpleJpaRepository.
  defp repository_links(java, repository, setup) do
    own = Enum.find_value(Java.hierarchy(java, repository), &tx(java, Java.annotations(&1)))
    # Spring Data's own interceptor: no order of @EnableTransactionManagement.
    setup = %{setup | proxy: :class, order: nil}

    for m <- Java.methods(java, repository),
        settings = tx(java, Java.annotations(m)) || own || implicit(m),
        settings != nil,
        do: {m.id, options(settings, setup)}
  end

  defp implicit(method) do
    cond do
      not inherited_from_data?(method) -> nil
      Java.method_name(method) in @writing -> %{"implicit" => true}
      true -> %{"implicit" => true, "read_only" => true}
    end
  end

  defp inherited_from_data?(method) do
    Enum.any?(
      method.attributes["inherited"] || [],
      &String.starts_with?(&1, "org.springframework.data.")
    )
  end

  ## Warnings

  defp not_enabled(java, class) do
    Diagnostic.warning(
      :aspect_not_enabled,
      "#{class.key}: @Transactional has no effect: transactions are not switched on " <>
        "(@EnableTransactionManagement, or Spring Boot with spring-tx)",
      location(java, class)
    )
  end

  defp location(java, class),
    do: %{"source" => java.artifact.source, "item" => "artifact", "element" => class.id}
end

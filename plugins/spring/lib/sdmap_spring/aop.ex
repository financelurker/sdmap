# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapSpring.Aop do
  @moduledoc """
  Spring AOP with `@Aspect` beans, as cross-cutting behaviour (see the
  specification's "Cross-cutting behaviour"): an `intercepts` link from
  each advice method (`@Before` → `before`, `@AfterReturning` →
  `after_returning`, `@AfterThrowing` → `after_throwing`, `@After` →
  `after`, `@Around` → `around`) to the methods of beans that its pointcut
  selects, with `binding: pattern` and the pointcut as written.

  Pointcuts are read and matched with `SdmapAspectJ.Pointcut`: inline in
  the advice annotation (`value`, or `pointcut` of `@AfterReturning` and
  `@AfterThrowing`), or named by `@Pointcut` methods of any class of the
  artifact (`service()` in the same class, `com.shop.Pointcuts.service()`
  elsewhere). Parameters that a pointcut binds (`@annotation(audited)`,
  `args(id, ..)`) take the types of the advice's or pointcut method's
  parameters, by their names in the class file or in `argNames`.

  Only methods that the proxy reaches are linked: methods of beans that
  are not aspects themselves, as `SdmapSpring.Aspects` decides for the
  switch of `@EnableAspectJAutoProxy`, `<aop:aspectj-autoproxy/>` or
  Spring Boot's AOP auto-configuration. Where every method that the proxy
  reaches in a class is selected, the link goes to the class; where that
  holds for every Spring component of a package (at least two), to the
  package, with `scope: {"represented_by": {"framework": "spring"}}`.
  `order` comes from `@Order` on the aspect. A selection that depends on
  the run (`this`, `target`, `args`, `@target`, `@args`, or a declaring
  type that only a super-type matches) gives heuristic links to methods.

  Warnings: `unresolved_pointcut` for a pointcut that does not parse, or
  that needs `cflow`, `if()`, a designator that Spring AOP does not
  support, or an unknown named pointcut (no link is guessed);
  `aspect_not_enabled` for aspects without a switch, or that are not
  beans; `aspect_not_supported` for what is not read yet: `<aop:config>`
  in XML, and `Advisor`, `MethodInterceptor`, `ProxyFactoryBean` and
  auto-proxy-creator beans.
  """

  alias SdmapAspectJ.Pointcut
  alias SdmapJavaArchive.{ClassFile, Descriptor}
  alias SdmapSdk.{Aspect, Diagnostic, Element, Link}
  alias SdmapSdk.Aspect.Index
  alias SdmapSpring.{Aspects, Beans, Java, WebAspects}

  @aspectj "org.aspectj.lang.annotation."
  @aspect @aspectj <> "Aspect"
  @pointcut @aspectj <> "Pointcut"
  @advices %{
    (@aspectj <> "Before") => "before",
    (@aspectj <> "AfterReturning") => "after_returning",
    (@aspectj <> "AfterThrowing") => "after_throwing",
    (@aspectj <> "After") => "after",
    (@aspectj <> "Around") => "around"
  }
  @join_points ~w(org.aspectj.lang.JoinPoint org.aspectj.lang.ProceedingJoinPoint
                  org.aspectj.lang.JoinPoint$StaticPart)
  @order "org.springframework.core.annotation.Order"
  @component "org.springframework.stereotype.Component"
  @unsupported_types [
    "org.springframework.aop.Advisor",
    "org.springframework.aop.support.DefaultPointcutAdvisor",
    "org.springframework.aop.support.NameMatchMethodPointcutAdvisor",
    "org.springframework.aop.support.RegexpMethodPointcutAdvisor",
    "org.springframework.aop.aspectj.AspectJExpressionPointcutAdvisor",
    "org.aopalliance.intercept.MethodInterceptor",
    "org.springframework.aop.framework.ProxyFactoryBean",
    "org.springframework.aop.framework.autoproxy.BeanNameAutoProxyCreator",
    "org.springframework.aop.framework.autoproxy.DefaultAdvisorAutoProxyCreator"
  ]
  @spring_scope %{"represented_by" => %{"framework" => "spring"}}

  @typedoc "What the analysis adds to the map."
  @type result :: %{links: [Link.t()], diagnostics: [Diagnostic.t()]}

  @typedoc "A file of the artifact: its path and content."
  @type file :: %{path: String.t(), content: binary()}

  @doc """
  The `intercepts` links and warnings of the `@Aspect` beans among the
  artifact's `classes`; `read` gives a class's bytes, `files` are the
  artifact's files (for XML), `values` the configuration.
  """
  @spec analyze(
          Java.t(),
          [Element.t()],
          WebAspects.reader(),
          [file()],
          SdmapSpringConfig.Values.t()
        ) ::
          result()
  def analyze(java, classes, read, files, values) do
    aspects = Enum.filter(classes, &Java.has?(java, Java.annotations(&1), @aspect))
    xml = xml(files)
    setup = Aspects.aop_setup(java, classes, values) || xml_setup(java, classes, values, xml)
    unsupported = unsupported(java, classes, xml)

    cond do
      aspects == [] ->
        %{links: [], diagnostics: unsupported}

      setup == nil ->
        %{links: [], diagnostics: unsupported ++ Enum.map(aspects, &not_enabled/1)}

      true ->
        {links, warnings} = advise(java, classes, read, aspects, setup)
        %{links: links, diagnostics: sort_diagnostics(unsupported ++ warnings)}
    end
  end

  defp sort_diagnostics(diagnostics),
    do: diagnostics |> Enum.uniq() |> Enum.sort_by(&{&1.location["element"], &1.message})

  ## Switches and what is not read yet

  defp xml(files) do
    for f <- files,
        String.ends_with?(String.downcase(f.path), ".xml"),
        is_binary(f.content),
        do: f
  end

  # `<aop:aspectj-autoproxy/>` switches it on as `@EnableAspectJAutoProxy`
  # does.
  defp xml_setup(java, classes, values, xml) do
    if Enum.any?(xml, &String.contains?(&1.content, ":aspectj-autoproxy")) do
      class_proxies? =
        Enum.any?(xml, &(&1.content =~ ~r/aspectj-autoproxy[^>]*proxy-target-class="true"/))

      %{
        proxy: if(class_proxies?, do: :class, else: :jdk),
        order: nil,
        heuristic: false,
        version: (Aspects.aop_setup(java, classes, values) || %{version: nil}).version
      }
    end
  end

  defp unsupported(java, classes, xml) do
    in_xml =
      for f <- xml,
          String.contains?(f.content, ":config") and String.contains?(f.content, "/schema/aop"),
          do:
            Diagnostic.warning(
              :aspect_not_supported,
              "#{f.path}: <aop:config> is not read yet; its advice is not linked",
              %{"source" => java.artifact.source, "item" => "artifact", "entry" => f.path}
            )

    beans =
      for class <- classes,
          m <- Java.methods(java, class),
          Beans.bean_method?(java, m),
          m.attributes["returns"] in @unsupported_types or
            implements_unsupported?(java, m.attributes["returns"]),
          do:
            warning(
              :aspect_not_supported,
              "#{class.key}: #{Java.method_name(m)} creates a #{short(m.attributes["returns"])}, " <>
                "which is not read yet; its advice is not linked",
              class
            )

    components =
      for class <- Aspects.beans(java, classes),
          Enum.any?(WebAspects.supertypes(java, class), &(&1 in @unsupported_types)),
          do:
            warning(
              :aspect_not_supported,
              "#{class.key} is an AOP Alliance interceptor or advisor, which is not read yet; " <>
                "its advice is not linked",
              class
            )

    in_xml ++ beans ++ components
  end

  defp implements_unsupported?(java, type) do
    case java.types[type] do
      nil -> false
      class -> Enum.any?(WebAspects.supertypes(java, class), &(&1 in @unsupported_types))
    end
  end

  defp short(type), do: type |> String.split(".") |> List.last()

  defp not_enabled(aspect) do
    warning(
      :aspect_not_enabled,
      "#{aspect.key}: @Aspect is not switched on (@EnableAspectJAutoProxy, " <>
        "or Spring Boot with aspectjweaver)",
      aspect
    )
  end

  ## Advice

  defp advise(java, classes, read, aspects, setup) do
    beans = Aspects.beans(java, classes)
    aspect_keys = MapSet.new(aspects, & &1.key)

    {bean_aspects, other_aspects} = Enum.split_with(aspects, &(&1 in beans))

    not_beans =
      for a <- other_aspects,
          do: warning(:aspect_not_enabled, "#{a.key}: an @Aspect that is not a bean", a)

    names = parameter_names(java, classes, read)
    named = named_pointcuts(java, classes, names)
    targets = targets(java, beans, aspect_keys, setup)
    index = Index.new(java.by_id, [])

    {links, warnings} =
      bean_aspects
      |> Enum.flat_map(fn aspect -> advices(java, aspect, names) end)
      |> Enum.map(&advice_links(java, index, &1, named, targets, setup))
      |> Enum.unzip()

    {Enum.sort_by(List.flatten(links), &Link.sort_key/1), not_beans ++ List.flatten(warnings)}
  end

  # The names of the parameters of every method of the classes that have
  # aspects or named pointcuts, by method key.
  defp parameter_names(java, classes, read) do
    for class <- classes,
        Enum.any?(Java.methods(java, class), &aop_method?(java, &1)),
        {:ok, bytes} <- [read.(class)],
        {:ok, parsed} <- [ClassFile.parse(bytes)],
        m <- parsed.methods,
        is_list(m.parameter_names),
        into: %{},
        do: {"#{class.key}##{m.name}#{m.descriptor}", m.parameter_names}
  end

  defp aop_method?(java, method) do
    annotations = Java.annotations(method)

    Java.has?(java, annotations, @pointcut) or
      Enum.any?(Map.keys(@advices), &Java.has?(java, annotations, &1))
  end

  # The advice methods of an aspect: {method, phase, expression, bindings, package}.
  defp advices(java, aspect, names) do
    for m <- Java.methods(java, aspect),
        {type, phase} <- Enum.sort(@advices),
        [a | _] <- [Java.find(java, Java.annotations(m), type)],
        expression = expression(a),
        do: %{
          aspect: aspect,
          method: m,
          phase: phase,
          expression: expression,
          bindings: bindings(m, a, names, expression),
          package: package(aspect.key)
        }
  end

  defp expression(a) do
    pointcut = Java.string(a, "pointcut")
    value = Java.string(a, "value")
    if pointcut in [nil, ""], do: value, else: pointcut
  end

  # Parameter names by `argNames`, or from the class file, as types.
  defp bindings(method, annotation, names, _expression) do
    types = parameter_types(method)

    names =
      case Java.string(annotation, "argNames") do
        text when is_binary(text) and text != "" ->
          text |> String.split(",") |> Enum.map(&String.trim/1)

        _ ->
          Map.get(names, method.key)
      end

    if is_list(names) and length(names) == length(types) do
      names
      |> Enum.zip(types)
      |> Enum.reject(fn {_name, type} -> type in @join_points end)
      |> Map.new()
    else
      %{}
    end
  end

  defp parameter_types(method) do
    case Descriptor.method(method.attributes["descriptor"] || "") do
      {:ok, {params, _returns}} -> params
      :error -> method.attributes["parameters"] || []
    end
  end

  # Named pointcuts by "Class.method" and, within their class, "method".
  defp named_pointcuts(java, classes, names) do
    for class <- classes,
        m <- Java.methods(java, class),
        [a | _] <- [Java.find(java, Java.annotations(m), @pointcut)],
        into: %{} do
      text = Java.string(a, "value") || ""
      parsed = Pointcut.parse(text)
      key = {class.key, Java.method_name(m), length(parameter_types(m))}
      {key, {parsed, bindings(m, a, names, text), package(class.key)}}
    end
  end

  defp resolver(named, aspect) do
    fn name, arity ->
      {class, method} =
        case String.split(name, ".") do
          [method] -> {aspect.key, method}
          parts -> {parts |> Enum.drop(-1) |> Enum.join("."), List.last(parts)}
        end

      case Map.get(named, {class, method, arity}) do
        {{:ok, pointcut}, bindings, package} -> {:ok, pointcut, bindings, package}
        _ -> :error
      end
    end
  end

  ## Join points

  # The methods that the proxy reaches, as join points, by class.
  defp targets(java, beans, aspect_keys, setup) do
    for class <- beans,
        not MapSet.member?(aspect_keys, class.key),
        methods =
          Enum.filter(Java.methods(java, class), &Aspects.reachable?(java, class, &1, setup)),
        methods != [] do
      supertypes = WebAspects.supertypes(java, class)
      class_annotations = annotation_types(java, Java.hierarchy(java, class))
      bean = bean_name(java, class)

      join_points =
        for m <- methods do
          {params, returns} = signature(m)

          {m,
           %{
             class: class.key,
             supertypes: supertypes,
             method: Java.method_name(m),
             parameters: params,
             returns: returns,
             modifiers: m.attributes["access"] || [],
             annotations: annotation_types(java, [m]),
             class_annotations: class_annotations,
             bean: bean
           }}
        end

      {class, join_points}
    end
  end

  defp annotation_types(_java, elements) do
    for e <- elements, a <- Java.annotations(e), is_binary(a["type"]), uniq: true, do: a["type"]
  end

  # The bean name: the stereotype's `value`, else the class name with a
  # lower-case first letter.
  defp bean_name(java, class) do
    explicit =
      Java.annotations(class)
      |> Enum.find_value(fn a ->
        if Java.has?(java, [a], @component), do: Java.string(a, "value")
      end)

    case explicit do
      name when is_binary(name) and name != "" ->
        name

      _ ->
        simple = class.key |> String.split(".") |> List.last() |> String.split("$") |> List.last()
        decapitalize(simple)
    end
  end

  defp decapitalize(<<a, b, _::binary>> = name) when a in ?A..?Z and b in ?A..?Z, do: name
  defp decapitalize(<<a, rest::binary>>) when a in ?A..?Z, do: <<a + 32, rest::binary>>
  defp decapitalize(name), do: name

  ## Links

  defp advice_links(java, index, advice, named, targets, setup) do
    case Pointcut.parse(advice.expression) do
      {:error, reason} ->
        {[], [unresolved(advice, "does not parse: #{reason}")]}

      {:ok, pointcut} ->
        opts = [
          bindings: advice.bindings,
          package: advice.package,
          resolve: resolver(named, advice.aspect)
        ]

        outcomes =
          for {class, join_points} <- targets,
              {m, jp} <- join_points,
              do: {class, m, Pointcut.match(pointcut, jp, opts)}

        reasons = for {_, _, {:unresolved, reason}} <- outcomes, uniq: true, do: reason
        warnings = Enum.map(reasons, &unresolved(advice, &1))
        {links(java, index, advice, outcomes, setup), warnings}
    end
  end

  # A link to a package (its Spring components) or a class where the
  # pointcut surely selects exactly the methods that the link stands for
  # (see `Aspects.covers?/4`), else a link to each selected method.
  defp links(java, index, advice, outcomes, setup) do
    selected = for {class, m, o} <- outcomes, o in [:yes, :maybe], do: {class, m, o}
    by_class = Enum.group_by(selected, fn {class, _, _} -> class end)

    whole =
      for {class, entries} <- by_class,
          Enum.all?(entries, fn {_, _, o} -> o == :yes end),
          Aspects.covers?(index, class.id, for({_, m, _} <- entries, do: m.id), setup),
          into: MapSet.new(),
          do: class.id

    packages = packages(java, index, by_class, whole, setup)
    methods = %{"methods" => Aspects.method_scope(setup)}
    in_package? = &(MapSet.member?(packages, &1.parent) and component?(java, &1))

    package_links =
      for p <- packages, do: link(advice, p, setup, scope: Map.merge(@spring_scope, methods))

    class_links =
      for {class, _} <- by_class,
          MapSet.member?(whole, class.id),
          not in_package?.(class),
          do: link(advice, class.id, setup, scope: methods)

    method_links =
      for {class, m, o} <- selected,
          not MapSet.member?(whole, class.id),
          do: link(advice, m.id, setup, heuristic: o == :maybe)

    package_links ++ class_links ++ method_links
  end

  # The packages whose link with `@spring_scope` stands for exactly the
  # methods of wholly selected classes: every method it stands for is in
  # a Spring component (at least two) that is wholly selected, by id.
  defp packages(java, index, by_class, whole, setup) do
    scope = %{"methods" => Aspects.method_scope(setup)}

    for {class, _} <- by_class,
        MapSet.member?(whole, class.id),
        component?(java, class),
        uniq: true do
      class.parent
    end
    |> Enum.filter(fn package_id ->
      match?(%{type: "namespace"}, java.by_id[package_id]) and
        package?(java, index, package_id, scope, whole)
    end)
    |> MapSet.new()
  end

  defp package?(java, index, package_id, scope, whole) do
    classes =
      index
      |> Index.places(Link.new("intercepts", "", package_id, %{"scope" => scope}))
      |> Enum.map(&java.by_id[&1].parent)
      |> Enum.uniq()
      |> Enum.map(&java.by_id[&1])
      |> Enum.filter(&component?(java, &1))

    length(classes) >= 2 and Enum.all?(classes, &MapSet.member?(whole, &1.id))
  end

  # A class that a Spring component represents: a stereotype bean.
  defp component?(java, %Element{type: "unit"} = class),
    do: class.attributes["kind"] == "class" and Beans.stereotypes(java, class) != []

  defp component?(_java, _element), do: false

  defp link(advice, to, setup, opts) do
    Aspect.intercepts(advice.method.id, to,
      phase: advice.phase,
      mechanism: if(setup.proxy == :woven, do: "weaving", else: "proxy"),
      binding: "pattern",
      stage: "invocation",
      pattern: advice.expression,
      order: order(advice.aspect),
      heuristic: opts[:heuristic] || setup.heuristic,
      scope: opts[:scope]
    )
  end

  defp order(aspect) do
    aspect
    |> Java.annotations()
    |> Enum.filter(&(&1["type"] == @order))
    |> Enum.flat_map(&Java.values(&1, "value"))
    |> Enum.find(&is_integer/1)
  end

  # A method's parameter and return types, from its descriptor.
  defp signature(m) do
    case Descriptor.method(m.attributes["descriptor"] || "") do
      {:ok, {params, returns}} -> {params, returns}
      :error -> {m.attributes["parameters"] || [], m.attributes["returns"] || "void"}
    end
  end

  defp package(class_key) do
    class_key |> String.split(".") |> Enum.drop(-1) |> Enum.join(".")
  end

  ## Diagnostics

  defp unresolved(advice, reason) do
    warning(
      :unresolved_pointcut,
      "#{advice.aspect.key}: #{Java.method_name(advice.method)} has the pointcut " <>
        "#{inspect(advice.expression)}, which cannot be resolved (#{reason}); nothing is linked " <>
        "where it depends on that",
      advice.aspect
    )
  end

  defp warning(code, message, class),
    do:
      Diagnostic.warning(code, message, %{
        "source" => class.source,
        "item" => "artifact",
        "element" => class.id
      })
end

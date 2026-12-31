# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapSpring.WebAspects do
  @moduledoc """
  What Spring Web puts round the HTTP endpoints of an artifact, also from other JARs
  of its application (`SdmapSpring.WebParts`), as
  cross-cutting behaviour (see the specification's "Cross-cutting
  behaviour"): an `intercepts` link from the method that runs to each
  place where it runs, with `mechanism: pipeline`.

    * **Servlet filters** (classes that implement `jakarta.servlet.Filter`
      or `javax.servlet.Filter`, or extend one of Spring's filters):
      `doFilter`, or `doFilterInternal` of a `OncePerRequestFilter`, runs
      `around` each endpoint whose path, within the servlet context,
      matches one of its URL patterns. A filter is mapped by a Spring
      Boot `FilterRegistrationBean` (`addUrlPatterns`, `setUrlPatterns`,
      `setOrder`, `setEnabled(false)`, read from the code of its `@Bean`
      method, also for a lambda), by `@WebFilter` (in a WAR, or with `@ServletComponentScan`),
      or by a `<filter-mapping>` of `web.xml` (URL patterns, or the name
      of the `DispatcherServlet`: `binding: registration`). In Spring
      Boot, a filter bean that no registration names is mapped to every
      request (`binding: global`). A filter that overrides `shouldNotFilter`
      may skip requests at run time: its links are heuristic.
    * **Handler interceptors** registered in `addInterceptors` of a
      `WebMvcConfigurer` (`addInterceptor(…)`, then `addPathPatterns`,
      `excludePathPatterns` and `order`, read from its code): its own
      `preHandle` runs `before`, `postHandle` `after_returning` and
      `afterCompletion` `after` each endpoint of Spring MVC whose path
      within the dispatcher servlet matches (without include patterns:
      every one, `binding: global`). An endpoint that an exclude pattern
      covers gets no link. A `preHandle` that always returns `false` has
      `proceeds: never`.
    * **Controller advice** (`@ControllerAdvice`, `@RestControllerAdvice`):
      each `@ExceptionHandler` method runs `after_throwing` the handler
      methods of the controllers in its scope (`basePackages`, `value`,
      `basePackageClasses`, `assignableTypes`, `annotations`; without
      them every controller), as a link to the controller class with the
      setting `error_handling` (`exceptions`: the annotation's classes, or
      else the parameter types named `…Exception`, `…Error` or
      `Throwable`; `status`: the constant of `@ResponseStatus`). An
      `@ExceptionHandler` of a controller itself handles that controller
      only (`binding: annotation`). An advice that implements
      `ResponseBodyAdvice` runs `beforeBodyWrite` `after_returning`, one
      that implements `RequestBodyAdvice` runs `beforeBodyRead` and
      `afterBodyRead` `before`; their `supports` decides at run time, so
      these links are heuristic.
    * **Before a handler method**: the `@ModelAttribute` methods of a
      controller and of each advice for it run `before` its handler methods,
      as a link to the controller class. `@InitBinder` methods run where a
      parameter is bound: heuristic links to the handler methods with
      parameters. What gets those arguments is in `SdmapSpring.Arguments`
      (`binding: registration`).
    * **WebFlux filters**: a bean that implements
      `org.springframework.web.server.WebFilter` runs `filter` `around`
      every endpoint of a reactive application (one that bundles
      `spring-webflux` but not `spring-webmvc`). In any other application
      it gets the warning `aspect_not_enabled`, and servlet filters,
      interceptors and advice get no link in a reactive one.

    * **Validation** of what a handler method takes: `isValid` of the
      application's own `ConstraintValidator`s runs `before` it for an
      object with `@Valid`, `@Validated` or an annotation named `Valid…`
      (`SdmapJavaFlow.Constraints`), and never lets it run
      (`proceeds: never`) if it accepts no value and no `BindingResult`
      takes the errors. From Spring 6.1 on, constraints on the parameters
      themselves count, and those on what the method returns
      (`after_returning`), unless the controller has `@Validated`, which
      puts a proxy round it (`SdmapSpring.Aspects`); with Spring 6, whose
      minor version decides, they are heuristic. All are heuristic where
      the artifact names no libraries, or is a WAR without Hibernate
      Validator, as its server may have one. Any other application without
      it checks nothing: a warning (`aspect_not_enabled`) for each such
      controller.

  Patterns are matched with `SdmapSpec.Pattern`: a servlet pattern `/x/*`
  stands for `/x/**`, `*.do` for `/**/*.do`, `/` and `/*` for every path;
  Spring's path patterns are read as they are. A link whose pattern meets
  the endpoint's path but does not cover all of it (such as `/admin/**`
  for `/{page}`) is heuristic, as is one that an exclude pattern meets
  without covering. The link keeps the pattern as written (`pattern`).
  `order` comes from `setOrder`, `order(…)` or `@Order` on the class.

  What is a bean only under a condition (`SdmapJavaFlow.Conditions`), as the
  class itself or as what registers it, runs only as a heuristic.

  A registration whose filter or interceptor class is not a class of the
  artifact gets the warning `unresolved_interceptor`; patterns that the
  code computes get `unresolved_pattern`. Neither links anything.
  """

  alias SdmapJavaArchive.{ClassFile, Descriptor}
  alias SdmapJavaFlow.{Conditions, Constraints}
  alias SdmapSdk.{Diagnostic, Element, Link}
  alias SdmapSpec.Contract

  alias SdmapSpring.{Arguments, Aspects, Beans, Java, PathPatterns, ValidatedObjects, Web}

  @filters ["jakarta.servlet.Filter", "javax.servlet.Filter"]
  @spring_filters "org.springframework.web.filter."
  @registration_bean "org.springframework.boot.web.servlet.FilterRegistrationBean"
  @component_scan "org.springframework.boot.web.servlet.ServletComponentScan"
  @web_filters ["jakarta.servlet.annotation.WebFilter", "javax.servlet.annotation.WebFilter"]
  @configurer "org.springframework.web.servlet.config.annotation.WebMvcConfigurer"
  @registry "org.springframework.web.servlet.config.annotation.InterceptorRegistry"
  @registration "org.springframework.web.servlet.config.annotation.InterceptorRegistration"
  @handler_interceptor "org.springframework.web.servlet.HandlerInterceptor"
  @web "org.springframework.web.bind.annotation."
  @advices [@web <> "ControllerAdvice", @web <> "RestControllerAdvice"]
  @exception_handler @web <> "ExceptionHandler"
  @model_attribute @web <> "ModelAttribute"
  @init_binder @web <> "InitBinder"
  @response_status @web <> "ResponseStatus"
  @response_body_advice "org.springframework.web.servlet.mvc.method.annotation.ResponseBodyAdvice"
  @request_body_advice "org.springframework.web.servlet.mvc.method.annotation.RequestBodyAdvice"
  @web_filter "org.springframework.web.server.WebFilter"
  @order "org.springframework.core.annotation.Order"
  @validated "org.springframework.validation.annotation.Validated"
  @errors ~w(org.springframework.validation.BindingResult org.springframework.validation.Errors)
  @collections [
    {"java.util.List", "of"},
    {"java.util.Set", "of"},
    {"java.util.Arrays", "asList"},
    {"java.util.Collections", "singletonList"},
    {"java.util.Collections", "singleton"}
  ]

  @interceptor_phases %{
    "preHandle" => "before",
    "postHandle" => "after_returning",
    "afterCompletion" => "after"
  }

  @typedoc """
  An endpoint as the analyzer served it: the `operation`, its path within
  the servlet context (with the dispatcher servlet's prefix), that prefix,
  the methods that handle it, and whether Spring MVC handles it (a
  request mapping or a functional route, not JAX-RS).
  """
  @type served :: %{
          operation: Element.t(),
          path: String.t(),
          dispatcher: String.t(),
          handlers: [Element.t()],
          mvc?: boolean()
        }

  @typedoc "What the analysis adds to the map."
  @type result :: %{
          links: [Link.t()],
          diagnostics: [Diagnostic.t()],
          objects: [Constraints.object()]
        }

  @typedoc "A reader of a class's bytes."
  @type reader :: (Element.t() -> {:ok, binary()} | {:error, term()})

  @doc """
  The `intercepts` links and warnings of the filters, interceptors and
  advice of the artifact's `classes`, round the `served` endpoints;
  `read` gives a class's bytes, `war_filters` are the filters of
  `web.xml` (see `SdmapSpring.War`), and `others` the classes that other artifacts
  of the application have for these endpoints (`SdmapSpring.WebParts`).
  """
  @spec analyze(Java.t(), [Element.t()], [Element.t()], reader(), [served()], [
          SdmapSpring.War.filter()
        ]) :: result()
  def analyze(java, classes, others, read, served, war_filters) do
    ctx = %{java: java, own: classes, classes: classes ++ others, read: read, served: served}

    {servlet, servlet_warnings} =
      if reactive?(java), do: {[], []}, else: servlet_links(ctx, war_filters)

    {reactive, reactive_warnings} = web_filters(ctx)
    {validation, validation_warnings, objects} = validation_links(ctx)
    {handling, links} = Enum.split_with(servlet ++ validation, &is_tuple/1)

    links =
      (links ++ reactive ++ ordered(handling))
      |> Enum.uniq_by(&Link.sort_key/1)
      |> Enum.sort_by(&Link.sort_key/1)

    # What is wrong with a class of another artifact is said there.
    elsewhere = MapSet.new(others, & &1.id)

    diagnostics =
      (servlet_warnings ++ reactive_warnings ++ validation_warnings)
      |> Enum.reject(&(&1.location["element"] in elsewhere))
      |> Enum.uniq()
      |> Enum.sort_by(&{&1.location["element"], &1.message})

    %{links: links, diagnostics: diagnostics, objects: objects}
  end

  defp servlet_links(ctx, war_filters) do
    {filters, filter_warnings} = filter_links(ctx, war_filters)
    {interceptors, interceptor_warnings} = interceptor_links(ctx)
    {arguments, first, argument_warnings} = argument_links(ctx)

    {filters ++ interceptors ++ advice_links(ctx, first) ++ arguments,
     filter_warnings ++ interceptor_warnings ++ argument_warnings}
  end

  ## Servlet filters

  defp filter_links(ctx, war_filters) do
    java = ctx.java
    filters = Enum.filter(ctx.classes, &filter?(java, &1))
    {registrations, warnings} = registrations(ctx)

    mappings =
      registered(java, registrations) ++
        bean_filters(ctx, filters, MapSet.new(registrations, & &1.class)) ++
        annotated_filters(ctx, filters) ++ xml_filters(java, war_filters)

    mappings =
      for m <- mappings do
        m
        |> Map.put_new(:conditional, m.element.key in java.conditional)
        |> Map.put(:patterns, servlet_patterns(m.patterns))
      end

    endpoints = endpoints(ctx.served, & &1.path, Enum.map(mappings, & &1.patterns))

    links =
      for m <- mappings,
          from <- filter_methods(java, m.element),
          link <- servlet_targets(ctx, m, from, endpoints),
          do: link

    {links, warnings}
  end

  defp registered(java, registrations) do
    for r <- registrations,
        r.enabled,
        filter = java.types[r.class] || Java.method(java, r.class),
        filter != nil do
      %{
        element: filter,
        conditional: r.conditional,
        patterns: if(r.patterns == [], do: ["/*"], else: r.patterns),
        order: r.order,
        binding: "pattern"
      }
    end
  end

  # In Spring Boot, a filter bean that no registration names runs for
  # every request.
  defp bean_filters(ctx, filters, named) do
    if boot?(ctx.java, ctx.classes) do
      made = made(ctx.java, ctx.classes)

      for class <- filters,
          bean?(ctx.java, made, class),
          not MapSet.member?(named, class.key),
          do: %{element: class, patterns: ["/*"], order: nil, binding: "global"}
    else
      []
    end
  end

  defp annotated_filters(ctx, filters) do
    java = ctx.java

    # Only Spring's scan looks at conditions, not a servlet container.
    war? = java.artifact.attributes["layout"] == "war"

    if war? or scans_components?(java, ctx.classes) do
      for class <- filters,
          a <- Enum.flat_map(@web_filters, &Java.find(java, Java.annotations(class), &1)),
          patterns = strings(a, "urlPatterns") ++ strings(a, "value"),
          patterns != [],
          do: %{
            element: class,
            patterns: patterns,
            order: nil,
            binding: "pattern",
            conditional: not war? and Conditions.of(java, class) != []
          }
    else
      []
    end
  end

  defp xml_filters(java, war_filters) do
    for f <- war_filters,
        class = java.types[f.class],
        class != nil,
        entry <- xml_mappings(f),
        do: Map.put(entry, :element, class)
  end

  defp xml_mappings(f) do
    by_pattern =
      if f.patterns == [],
        do: [],
        else: [%{patterns: f.patterns, order: nil, binding: "pattern"}]

    by_servlet =
      if f.dispatcher, do: [%{patterns: [], order: nil, binding: "registration"}], else: []

    by_pattern ++ by_servlet
  end

  defp filter?(java, class) do
    concrete?(class) and
      Enum.any?(supertypes(java, class), fn t ->
        t in @filters or String.starts_with?(t, @spring_filters)
      end)
  end

  # The method a filter runs: `doFilterInternal` or `doFilter`, the
  # nearest one with code in the artifact; with whether it may skip
  # requests (`shouldNotFilter`).
  defp filter_methods(_java, %{type: "function"} = lambda), do: [{lambda, false}]

  defp filter_methods(java, class) do
    hierarchy = Java.super_classes(java, class)

    method =
      Enum.find_value(~w(doFilterInternal doFilter), fn name ->
        Enum.find_value(hierarchy, fn c ->
          Enum.find(Java.methods(java, c), &(Java.method_name(&1) == name and has_code?(&1)))
        end)
      end)

    skips? =
      Enum.any?(hierarchy, fn c ->
        Enum.any?(Java.methods(java, c), &(Java.method_name(&1) == "shouldNotFilter"))
      end)

    if method, do: [{method, skips?}], else: []
  end

  # Links from a filter method to the endpoints its mapping matches,
  # within the servlet context.
  defp servlet_targets(ctx, mapping, {method, skips?}, endpoints) do
    order = mapping.order || class_order(ctx.java, mapping.element)

    for {pattern, heuristic, s} <- servlet_match(mapping, endpoints),
        do:
          link(method, s.operation, "around", mapping.binding,
            stage: "transport",
            pattern: pattern,
            order: order,
            heuristic: heuristic or skips? or mapping.conditional
          )
  end

  defp servlet_match(%{binding: "registration"}, endpoints),
    do: for({s, _} <- endpoints.all, s.mvc?, do: {nil, false, s})

  defp servlet_match(%{binding: "global"}, endpoints),
    do: for({s, _} <- endpoints.all, do: {nil, false, s})

  defp servlet_match(mapping, endpoints) do
    for {s, address} <- met(endpoints, mapping.patterns) do
      case PathPatterns.fit(mapping.patterns, address, endpoints.meeting) do
        {:covers, {_written, "/**"}} -> {nil, false, s}
        {fit, {written, _canonical}} -> {written, fit == :meets, s}
      end
    end
  end

  # The endpoints, their addresses and which of the patterns meet them.
  defp endpoints(served, path, lists) do
    all = Enum.map(served, &{&1, address(&1.operation, path.(&1))})

    %{
      all: all,
      by_address:
        all
        |> Enum.with_index()
        |> Enum.group_by(fn {{_, address}, _} -> address end, fn {e, i} -> {i, e} end),
      meeting: PathPatterns.meeting(lists, Enum.map(all, &elem(&1, 1)))
    }
  end

  # The endpoints that some of the patterns meet, as they were served.
  defp met(endpoints, patterns) do
    addresses =
      for pattern <- Map.keys(patterns),
          address <- Map.get(endpoints.meeting.addresses, pattern, []),
          uniq: true,
          do: address

    addresses
    |> Enum.flat_map(&endpoints.by_address[&1])
    |> Enum.sort_by(&elem(&1, 0))
    |> Enum.map(&elem(&1, 1))
  end

  defp servlet_patterns(patterns), do: path_patterns(patterns, &servlet_pattern/1)

  # Patterns by address, each as `{written, canonical}`.
  defp path_patterns(patterns, canonical \\ & &1) do
    PathPatterns.new(
      for written <- patterns, p = canonical.(written) do
        {Contract.http_address("ANY", p), {written, p}}
      end
    )
  end

  # A servlet URL pattern in the syntax of `SdmapSpec.Pattern`.
  defp servlet_pattern(p) when p in ["/", "/*", ""], do: "/**"

  defp servlet_pattern("*." <> extension), do: "/**/*." <> extension

  defp servlet_pattern(p) do
    if String.ends_with?(p, "/*"), do: String.trim_trailing(p, "/*") <> "/**", else: p
  end

  defp address(operation, path), do: Contract.http_address(operation_method(operation), path)

  defp operation_method(operation), do: get_in(operation.attributes, ["http", "method"]) || "ANY"

  ## FilterRegistrationBean

  # The registrations of the `@Bean` methods that create a
  # FilterRegistrationBean: filter class, URL patterns, order, enabled.
  defp registrations(ctx) do
    java = ctx.java

    found =
      for class <- ctx.classes,
          methods = Enum.filter(Java.methods(java, class), &registration_method?(java, &1)),
          methods != [],
          {:ok, bytes} <- [ctx.read.(class)],
          {:ok, parsed} <- [ClassFile.parse(bytes, addresses: registration_targets())],
          method <- methods,
          m <- parsed.methods,
          "#{class.key}##{m.name}#{m.descriptor}" == method.key,
          do: registration(java, class, method, m)

    {for({:ok, r} <- found, do: r), for({:error, d} <- found, do: d)}
  end

  defp registration_method?(java, method),
    do:
      Beans.bean_method?(java, method) and
        String.starts_with?(method.attributes["returns"] || "", @registration_bean)

  defp registration_targets do
    [
      {@registration_bean, "<init>"},
      {@registration_bean, "setFilter"},
      {@registration_bean, "addUrlPatterns"},
      {@registration_bean, "setUrlPatterns"},
      {@registration_bean, "setOrder"},
      {@registration_bean, "setEnabled"}
    ] ++ @collections
  end

  defp registration(java, class, method, m) do
    sites = m.addresses

    filter =
      Enum.find_value(sites, fn
        %{call: {@registration_bean, name, _}} = site when name in ["<init>", "setFilter"] ->
          case site.arguments do
            [_ | _] -> object_type(java, method, site, 0)
            [] -> nil
          end

        _ ->
          nil
      end) || registered_lambda(method)

    {patterns, unresolved?} = url_patterns(sites)

    cond do
      filter == nil ->
        {:error, unresolved(:unresolved_interceptor, class, method, "the filter")}

      unresolved? ->
        {:error, unresolved(:unresolved_pattern, class, method, "the URL patterns")}

      true ->
        {:ok,
         %{
           class: filter,
           conditional:
             class.key in java.conditional or Conditions.of_bean(java, class, method) != [],
           patterns: patterns,
           order: int_argument(sites, "setOrder"),
           enabled: int_argument(sites, "setEnabled") != 0
         }}
    end
  end

  # The key of the lambda that a registration gets as its filter.
  defp registered_lambda(method) do
    nodes = get_in(method.attributes, ["control_flow", "nodes"]) || []

    lambdas =
      for {%{"lambda" => true, "method" => key}, i} <- Enum.with_index(nodes),
          into: %{},
          do: {%{"node" => i}, key}

    Enum.find_value(nodes, fn
      %{"method" => @registration_bean <> "#" <> call, "from" => [filter | _]} ->
        if call =~ ~r/^(<init>|setFilter)\(/, do: lambdas[filter]

      _ ->
        nil
    end)
  end

  # The URL patterns of `addUrlPatterns(…)` and `setUrlPatterns(List.of(…))`,
  # and whether one is not a constant.
  defp url_patterns(sites) do
    {patterns, unresolved?, _pending} = Enum.reduce(sites, {[], false, nil}, &url_pattern/2)
    {Enum.uniq(patterns), unresolved?}
  end

  defp url_pattern(%{call: {@registration_bean, "addUrlPatterns", _}} = site, {acc, bad?, _}) do
    {texts, ok?} = array_texts(site, 0)
    {acc ++ texts, bad? or not ok?, nil}
  end

  defp url_pattern(%{call: {@registration_bean, "setUrlPatterns", _}}, {acc, bad?, pending}) do
    case pending do
      {texts, ok?} -> {texts, bad? or not ok?, nil}
      nil -> {acc, true, nil}
    end
  end

  defp url_pattern(%{call: {class, name, _}} = site, {acc, bad?, pending}) do
    if {class, name} in @collections,
      do: {acc, bad?, collection_texts(site)},
      else: {acc, bad?, pending}
  end

  defp collection_texts(site) do
    case site.details do
      [{:array, _}] ->
        array_texts(site, 0)

      _ ->
        texts = Enum.map(site.arguments, &constant_text/1)
        {Enum.reject(texts, &is_nil/1), Enum.all?(texts, &is_binary/1)}
    end
  end

  # The constant texts of an array argument, and whether all are constant.
  defp array_texts(site, index) do
    case Enum.at(site.details, index) do
      {:array, values} ->
        texts = Enum.map(values, &constant_text/1)
        {Enum.reject(texts, &is_nil/1), Enum.all?(texts, &is_binary/1)}

      _ ->
        {[], false}
    end
  end

  defp constant_text([{:text, text}]), do: text
  defp constant_text(_value), do: nil

  defp int_argument(sites, name) do
    Enum.find_value(sites, fn
      %{call: {@registration_bean, ^name, _}, details: [{:int, n}]} -> n
      _ -> nil
    end)
  end

  ## Handler interceptors

  defp interceptor_links(ctx) do
    java = ctx.java

    found =
      for class <- ctx.classes,
          @configurer in supertypes(java, class),
          method =
            Enum.find(Java.methods(java, class), &(Java.method_name(&1) == "addInterceptors")),
          method != nil,
          {:ok, bytes} <- [ctx.read.(class)],
          {:ok, parsed} <- [ClassFile.parse(bytes, addresses: interceptor_targets())],
          m <- parsed.methods,
          "#{class.key}##{m.name}#{m.descriptor}" == method.key,
          registration <- interceptor_registrations(java, class, method, m.addresses),
          do: {registration, class.key in java.conditional}

    registrations =
      for {{:ok, r}, conditional?} <- found do
        r
        |> Map.merge(%{include: path_patterns(r.include), exclude: path_patterns(r.exclude)})
        |> Map.put(:conditional, conditional?)
      end

    endpoints =
      ctx.served
      |> Enum.filter(& &1.mvc?)
      |> endpoints(&dispatched/1, Enum.flat_map(registrations, &[&1.include, &1.exclude]))

    links =
      for r <- registrations,
          interceptor = java.types[r.class],
          {from, phase} <- interceptor_methods(java, interceptor),
          {s, address} <- if(r.include == %{}, do: endpoints.all, else: met(endpoints, r.include)),
          {pattern, binding, heuristic} <- interceptor_match(r, address, endpoints.meeting),
          do:
            link(from, s.operation, phase, binding,
              stage: "dispatch",
              pattern: pattern,
              order: r.order,
              heuristic: heuristic or r.conditional,
              proceeds: if(phase == "before" and Constraints.rejects?(from), do: "never")
            )

    {links, for({{:error, d}, _} <- found, do: d)}
  end

  defp interceptor_targets do
    [
      {@registry, "addInterceptor"},
      {@registry, "addWebRequestInterceptor"},
      {@registration, "addPathPatterns"},
      {@registration, "excludePathPatterns"},
      {@registration, "order"}
    ] ++ @collections
  end

  # The registrations in bytecode order: each `addInterceptor` starts one,
  # the calls on its registration up to the next one belong to it.
  defp interceptor_registrations(java, class, method, sites) do
    sites
    |> Enum.reduce([], fn site, acc ->
      case {site.call, acc} do
        {{@registry, "addInterceptor", _}, _} ->
          [start(java, class, method, site) | acc]

        {{@registration, name, _}, [{:ok, r} | rest]} ->
          [add(r, name, site, class, method) | rest]

        _ ->
          acc
      end
    end)
    |> Enum.reverse()
  end

  defp start(java, class, method, site) do
    case object_type(java, method, site, 0) do
      nil ->
        {:error, unresolved(:unresolved_interceptor, class, method, "an interceptor")}

      type ->
        if java.types[type] != nil and @handler_interceptor in supertypes(java, java.types[type]),
          do: {:ok, %{class: type, include: [], exclude: [], order: nil}},
          else: {:error, unresolved(:unresolved_interceptor, class, method, "an interceptor")}
    end
  end

  defp add(r, "order", %{details: [{:int, n}]}, _class, _method), do: {:ok, %{r | order: n}}
  defp add(r, "order", _site, _class, _method), do: {:ok, r}

  defp add(r, name, site, class, method) do
    {texts, ok?} =
      case site.details do
        [{:array, _}] -> array_texts(site, 0)
        _ -> {[], false}
      end

    cond do
      not ok? ->
        {:error, unresolved(:unresolved_pattern, class, method, "the path patterns")}

      name == "addPathPatterns" ->
        {:ok, %{r | include: r.include ++ texts}}

      true ->
        {:ok, %{r | exclude: r.exclude ++ texts}}
    end
  end

  # The interceptor's own methods with code, in the artifact.
  defp interceptor_methods(java, class) do
    for c <- Java.super_classes(java, class),
        m <- Java.methods(java, c),
        phase = @interceptor_phases[Java.method_name(m)],
        phase != nil,
        has_code?(m),
        uniq: true,
        do: {m, phase}
  end

  # The path of an endpoint within its dispatcher servlet.
  defp dispatched(s) do
    path = String.replace_prefix(s.path, s.dispatcher, "")
    if path == "", do: "/", else: path
  end

  defp interceptor_match(r, address, meeting) do
    {pattern, binding, heuristic} =
      case PathPatterns.fit(r.include, address, meeting) do
        nil -> {nil, "global", false}
        {fit, {written, _}} -> {written, "pattern", fit == :meets}
      end

    case PathPatterns.fit(r.exclude, address, meeting) do
      nil -> [{pattern, binding, heuristic}]
      {:covers, _} -> []
      {:meets, _} -> [{pattern, binding, true}]
    end
  end

  ## The order of what runs next to a handler method

  # The links whose place among others Spring fixes come as `{when, link}`,
  # where `when` is one of:
  #
  #   * `{:model, place}`: for the model, before any argument,
  #   * `{:argument, place}`: while it gets the arguments
  #     (`SdmapSpring.Arguments`), or after all of them,
  #   * `{:result, place}`: with what the handler method returned.
  #
  # `order` counts the different places of each target from the outside in:
  # those of a controller below 0, those of a handler method from 1 on. Two
  # with the same place have the same `order`: Spring does not fix which of
  # them runs first. A place `{:from, place}` is that one or any after it, so
  # all of these are one.
  defp ordered(handling) do
    for {{_to, kind}, same} <-
          Enum.group_by(handling, fn {{kind, _}, link} -> {link.to, kind} end),
        same = joined(for {{_, place}, link} <- same, do: {place, link}),
        places = same |> Enum.map(&elem(&1, 0)) |> Enum.uniq() |> Enum.sort(),
        order = places |> Enum.with_index() |> Map.new(),
        {place, link} <- same do
      order =
        case kind do
          :model -> order[place] - length(places)
          :argument -> order[place] + 1
          # The first one to run is the innermost.
          :result -> -order[place] - 1
        end

      %{link | attributes: Map.put(link.attributes, "order", order)}
    end
  end

  defp joined(same) do
    case for {{:from, place}, _} <- same, do: place do
      [] ->
        same

      open ->
        from = Enum.min(open)

        Enum.map(same, fn
          {{:from, _}, link} -> {from, link}
          {place, link} -> {min(place, from), link}
        end)
    end
  end

  ## Arguments of handler methods

  defp argument_links(ctx) do
    {runs, first, warnings} = Arguments.runs(ctx.java, ctx.classes, handlers(ctx), ctx.read)

    {for {method, handler, heuristic, place} <- runs do
       {{:argument, place},
        link(method, handler, "before", "registration", stage: "handling", heuristic: heuristic)}
     end, first, warnings}
  end

  # The handler methods of Spring MVC. Those that Spring Data REST serves
  # are repositories, not methods.
  defp handlers(ctx) do
    for %{mvc?: true} = s <- ctx.served,
        %{type: "function"} = h <- s.handlers,
        uniq: true,
        do: h
  end

  ## Controller advice

  # Spring asks the advice in its `@Order`, those without one last, then the
  # controller itself.
  @last 2_147_483_647

  defp advice_links(ctx, first) do
    java = ctx.java
    controllers = Enum.filter(ctx.own, &Web.controller?(java, &1))
    bound = bound_handlers(ctx)

    advised =
      for class <- ctx.classes,
          a = advice(java, class),
          a != nil,
          {binding, pattern} = scope_binding(a),
          controller <- Enum.filter(controllers, &in_scope?(java, a, &1)),
          {from, runs, settings, heuristic} <- advice_methods(java, class),
          order <- [class_order(java, class)],
          {target, phase, place} <- places(java, runs, controller, {bound, first}, order || @last),
          link =
            link(from, target, phase, binding,
              stage: "handling",
              pattern: pattern,
              order: order,
              heuristic: heuristic or class.key in java.conditional,
              settings: settings
            ),
          do: if(place, do: {place, link}, else: link)

    local =
      for controller <- controllers,
          m <- Java.methods(java, controller),
          settings = exception_handler(java, m),
          settings != nil,
          do:
            link(m, controller, "after_throwing", "annotation",
              stage: "handling",
              settings: settings
            )

    own =
      for controller <- controllers,
          class <- Java.super_classes(java, controller),
          {m, runs, settings, heuristic} <- preparing(java, class),
          {target, phase, place} <-
            places(java, runs, controller, {bound, first}, @last + 1),
          do:
            {place,
             link(m, target, phase, "annotation",
               stage: "handling",
               heuristic: heuristic,
               settings: settings
             )}

    advised ++ local ++ own
  end

  # What a method of an advice or a controller runs round, with its phase and
  # its place there (`ordered/1`): the controller, or, for a binder or a
  # body, its handler methods with something to bind or to read.
  defp places(_java, :error, controller, _handlers, _order),
    do: [{controller, "after_throwing", nil}]

  defp places(_java, :result, controller, _handlers, order),
    do: [{controller, "after_returning", {:result, order}}]

  defp places(_java, :model, controller, _handlers, order),
    do: [{controller, "before", {:model, order}}]

  defp places(java, runs, controller, {bound, first}, order) do
    for class <- Java.super_classes(java, controller),
        handler <- bound[class.key] || [],
        i = parameter(runs, first[handler.id]),
        do: {handler, "before", {:argument, Arguments.at(i, runs, order)}}
  end

  # Where Spring itself binds none, a resolver may still ask for a binder: from
  # the first parameter on.
  defp parameter(:binder, first), do: first.bound || 0
  defp parameter(_reads, first), do: first.body

  # The handler methods with parameters, by the key of their class.
  defp bound_handlers(ctx) do
    for %{attributes: %{"parameters" => [_ | _]}} = h <- handlers(ctx), reduce: %{} do
      acc -> Map.update(acc, Java.owner(ctx.java, h).key, [h], &[h | &1])
    end
  end

  # The methods of a class that run before a handler method: those that
  # give its model something, and those that set up a binder.
  defp preparing(java, class) do
    for m <- Java.methods(java, class),
        {annotation, runs, heuristic} <- [
          {@model_attribute, :model, false},
          {@init_binder, :binder, true}
        ],
        Java.has?(java, Java.annotations(m), annotation),
        not Web.mapped?(java, m),
        do: {m, runs, nil, heuristic}
  end

  defp advice_methods(java, class) do
    handlers =
      for m <- Java.methods(java, class),
          settings = exception_handler(java, m),
          settings != nil,
          do: {m, :error, settings, false}

    types = supertypes(java, class)

    bodies =
      for {interface, name, runs} <- [
            {@response_body_advice, "beforeBodyWrite", :result},
            {@request_body_advice, "beforeBodyRead", :resolve},
            {@request_body_advice, "afterBodyRead", :read}
          ],
          interface in types,
          m <- Java.methods(java, class),
          Java.method_name(m) == name,
          has_code?(m),
          do: {m, runs, nil, true}

    handlers ++ bodies ++ preparing(java, class)
  end

  # The settings of an @ExceptionHandler method, or nil.
  defp exception_handler(java, method) do
    case Java.find(java, Java.annotations(method), @exception_handler) do
      [a | _] ->
        declared = classes(a, "value")

        exceptions =
          if declared == [],
            do: Enum.filter(method.attributes["parameters"] || [], &exception_name?/1),
            else: declared

        status =
          case Java.find(java, Java.annotations(method), @response_status) do
            [s | _] -> constant(s, "value") || constant(s, "code")
            [] -> nil
          end

        %{"error_handling" => Java.settings(%{"exceptions" => exceptions, "status" => status})}

      [] ->
        nil
    end
  end

  defp exception_name?(type),
    do:
      String.ends_with?(type, "Exception") or String.ends_with?(type, "Error") or
        type == "java.lang.Throwable"

  # How an advice selects its controllers: by packages (`pattern`, the
  # packages as written), by types or annotations (`registration`), or
  # not at all (`global`).
  defp scope_binding(a) do
    packages = strings(a, "value") ++ strings(a, "basePackages")

    cond do
      packages != [] ->
        {"pattern", packages |> Enum.uniq() |> Enum.sort() |> Enum.join(", ")}

      Enum.any?(~w(basePackageClasses assignableTypes annotations), &(classes(a, &1) != [])) ->
        {"registration", nil}

      true ->
        {"global", nil}
    end
  end

  @doc """
  The `@ControllerAdvice` or `@RestControllerAdvice` annotation of
  `class`, or nil.
  """
  @spec advice(Java.t(), Element.t()) :: map() | nil
  def advice(java, class) do
    @advices |> Enum.flat_map(&Java.find(java, Java.annotations(class), &1)) |> List.first()
  end

  @doc """
  Whether the advice annotation `a` applies to `controller`, as Spring's
  `HandlerTypePredicate` tells: any of its selectors holds, and without
  selectors it applies to every controller.
  """
  @spec in_scope?(Java.t(), map(), Element.t()) :: boolean()
  def in_scope?(java, a, controller) do
    packages =
      strings(a, "value") ++
        strings(a, "basePackages") ++ Enum.map(classes(a, "basePackageClasses"), &package/1)

    types = classes(a, "assignableTypes")
    annotations = classes(a, "annotations")

    if packages == [] and types == [] and annotations == [] do
      true
    else
      Enum.any?(packages, &String.starts_with?(controller.key, &1 <> ".")) or
        Enum.any?(types, &(&1 in supertypes(java, controller))) or
        Enum.any?(annotations, &Java.has?(java, Java.annotations(controller), &1))
    end
  end

  defp package(class_name) do
    class_name |> String.split(".") |> Enum.drop(-1) |> Enum.join(".")
  end

  ## Validation

  # The application's own rules for what the handler methods take and
  # return, as a link to each of those methods.
  defp validation_links(%{java: java} = ctx) do
    handlers = handlers(ctx)
    version = Aspects.spring_version(java)

    found =
      for h <- handlers,
          {check, how, place} <- checks(java, h, version),
          do: {check, h, how, place}

    case validator(java) do
      :none ->
        {[],
         for {_check, handler, _how, _place} <- found,
             class = Java.owner(java, handler),
             uniq: true do
           text = "its constraints have no effect: Hibernate Validator is not bundled"
           warning(:aspect_not_enabled, "#{class.key}: #{text}", java, class)
         end, []}

      known ->
        {for {check, handler, {phase, sure?, proceeds}, place} <- found do
           {{:argument, place},
            link(checking(java, check), handler, phase, "annotation",
              stage: "handling",
              heuristic: known == :possible or not sure?,
              proceeds: proceeds
            )}
         end, [], for({{:object, _, _} = o, _, _, _} <- found, uniq: true, do: o)}
    end
  end

  defp checking(java, {:object, _, _} = o), do: ValidatedObjects.element(java.artifact, o)
  defp checking(_java, check), do: check

  # Whether the application has a validator. A WAR may get it from its
  # server.
  defp validator(java) do
    libraries = libraries(java)

    cond do
      "hibernate-validator" in libraries or java.switches[:validation] != nil -> :sure
      libraries == [] or java.artifact.attributes["layout"] == "war" -> :possible
      true -> :none
    end
  end

  # The checks of a handler method: those of its objects, and those of
  # Spring's own method validation.
  defp checks(java, handler, version) do
    %{before: before, after: returned} = method_checks(java, handler, version)
    known = is_integer(version) and version > 6
    together = together(java, handler, version)

    before =
      for {check, sure?} <- before,
          into: %{},
          do: {check, before(java, check, sure? and known)}

    objects = object_checks(java, handler)
    before = Map.merge(before, Map.new(objects, fn {check, {own, _i}} -> {check, own} end))
    all = {length(handler.attributes["parameters"] || []), 0, 0}

    returned
    |> Enum.reduce(before, fn {check, sure?}, found ->
      own = {"after_returning", sure? and known, nil}
      Map.update(found, check, own, fn {_, first?, _} -> {"around", first?, nil} end)
    end)
    |> Enum.sort()
    |> Enum.map(fn {check, how} ->
      case objects[check] do
        {_own, i} when together == :never -> {check, how, Arguments.at(i, :validate)}
        {_own, i} when together == :possible -> {check, how, {:from, Arguments.at(i, :validate)}}
        _ -> {check, how, all}
      end
    end)
  end

  defp before(java, check, sure?),
    do: {"before", sure?, if(Aspects.rejects?(java, check), do: "never")}

  defp object_checks(java, handler) do
    for m <- Constraints.declarations(java, handler),
        {{annotations, type, generic}, i} <- Enum.with_index(Constraints.parameters(m)),
        groups = groups(java, annotations),
        groups != nil,
        {check, sure?} <- Constraints.of_object(java.constraints, type, generic, groups),
        reduce: %{} do
      found ->
        errors? = Enum.at(m.attributes["parameters"], i + 1) in @errors
        own = if errors?, do: {"before", sure?, nil}, else: before(java, check, sure?)
        Map.update(found, check, {own, i}, fn {other, j} -> {max(other, own), min(i, j)} end)
    end
  end

  # The groups that the parameter's object is checked in, or nil if it is
  # not checked.
  defp groups(java, annotations) do
    named = Enum.filter(annotations, &(&1["type"] =~ ~r/\.Valid[^.]*\z/))

    case Java.find(java, annotations, @validated) ++ named do
      [a | _] -> classes(a, "value")
      [] -> nil
    end
  end

  # Spring validates the values of a handler method itself from 6.1 on, if
  # one has a constraint and the controller no `@Validated`.
  defp method_checks(java, handler, version) do
    if checks_methods?(java, handler, version),
      do: Constraints.of_method(java.constraints, handler, []),
      else: %{before: [], after: []}
  end

  defp checks_methods?(java, handler, version) do
    (version == nil or version >= 6) and
      java
      |> Java.owner(handler)
      |> Java.annotations()
      |> then(&Java.find(java, &1, @validated)) == []
  end

  # Whether Spring checks the objects of a handler method together with its
  # other values, after it got all arguments, instead of each with its
  # argument: `:possible` where only the minor version tells.
  defp together(java, handler, version) do
    checked? =
      checks_methods?(java, handler, version) and
        Enum.any?(Constraints.declarations(java, handler), fn m ->
          Enum.any?(Constraints.parameters(m), fn {annotations, type, _generic} ->
            Enum.any?(annotations, &Constraints.constraint?(java, &1)) or
              (Constraints.valid?(annotations) and
                 (type in ["java.util.List", "java.util.Map"] or String.ends_with?(type, "[]")))
          end)
        end)

    cond do
      not checked? -> :never
      version == nil or version == 6 -> :possible
      true -> :surely
    end
  end

  ## WebFlux

  defp web_filters(ctx) do
    java = ctx.java

    filters =
      for class <- ctx.classes,
          concrete?(class),
          @web_filter in supertypes(java, class),
          do: class

    made = if filters == [], do: MapSet.new(), else: made(java, ctx.classes)
    filters = Enum.filter(filters, &bean?(java, made, &1))

    cond do
      filters == [] ->
        {[], []}

      reactive?(java) ->
        links =
          for class <- filters,
              m <- Java.methods(java, class),
              Java.method_name(m) == "filter",
              has_code?(m),
              s <- ctx.served,
              do:
                link(m, s.operation, "around", "global",
                  stage: "transport",
                  order: class_order(java, class),
                  heuristic: class.key in java.conditional
                )

        {links, []}

      true ->
        {[],
         Enum.map(filters, fn class ->
           warning(
             :aspect_not_enabled,
             "#{class.key}: WebFilter has no effect: the application is not reactive " <>
               "(spring-webflux without spring-webmvc)",
             java,
             class
           )
         end)}
    end
  end

  ## Helpers

  defp link(from, to, phase, binding, opts) do
    contract? = to.type == "operation"

    SdmapSdk.Aspect.intercepts(from.id, to.id,
      phase: phase,
      mechanism: "pipeline",
      binding: binding,
      side: if(contract?, do: "in"),
      stage: opts[:stage],
      pattern: opts[:pattern],
      order: opts[:order],
      heuristic: opts[:heuristic],
      proceeds: opts[:proceeds],
      settings: opts[:settings] || %{}
    )
  end

  @doc """
  Whether the artifact is a reactive web application: it bundles
  `spring-webflux` but not `spring-webmvc`.
  """
  @spec reactive?(Java.t()) :: boolean()
  def reactive?(java) do
    libraries = libraries(java)
    "spring-webflux" in libraries and "spring-webmvc" not in libraries
  end

  @doc "The Maven artifact ids of the libraries that the artifact bundles."
  @spec libraries(Java.t()) :: [String.t()]
  def libraries(java) do
    for e <- Map.values(java.by_id),
        e.type == "library",
        artifact = e.attributes["artifact"] || file_artifact(e.attributes["path"]),
        artifact != nil,
        do: artifact
  end

  defp file_artifact(nil), do: nil

  defp file_artifact(path) do
    case Regex.run(~r/\A([a-z][a-z0-9-]*?)-\d[\w.]*\.jar\z/, Path.basename(path)) do
      [_, artifact] -> artifact
      nil -> nil
    end
  end

  @doc """
  Whether the artifact is a Spring Boot application: in Boot's layout, or
  with a `@SpringBootApplication` among its `classes`.
  """
  @spec boot?(Java.t(), [Element.t()]) :: boolean()
  def boot?(java, classes) do
    java.artifact.attributes["layout"] == "spring-boot" or
      Enum.any?(classes, &("application" in Beans.stereotypes(java, &1)))
  end

  defp scans_components?(java, classes),
    do: Enum.any?(classes, &Java.has?(java, Java.annotations(&1), @component_scan))

  @doc """
  Whether `analyze/6` or `SdmapSpring.Arguments` may need a class to tell what runs
  round endpoints: as something that runs there, or as what registers or makes it.
  """
  @spec part?(Java.t(), Element.t()) :: boolean()
  def part?(java, class) do
    advice(java, class) != nil or runs?(java, class) or
      scans_components?(java, [class]) or "application" in Beans.stereotypes(java, class) or
      Enum.any?(Java.methods(java, class), &makes_part?(java, &1))
  end

  defp runs?(java, class) do
    Enum.any?(supertypes(java, class), fn type ->
      type in [@configurer, @web_filter | Arguments.converters() ++ @filters] or
        String.starts_with?(type, @spring_filters)
    end)
  end

  defp makes_part?(java, method) do
    Beans.bean_method?(java, method) and
      (registration_method?(java, method) or
         case java.types[method.attributes["returns"]] do
           nil -> false
           class -> runs?(java, class)
         end)
  end

  @doc """
  Whether a class is a bean by its own annotations or Spring XML, or is
  among the classes `made/2` found.
  """
  @spec bean?(Java.t(), MapSet.t(String.t()), Element.t()) :: boolean()
  def bean?(java, made, class) do
    Beans.stereotypes(java, class) != [] or Map.has_key?(java.xml_beans, class.key) or
      class.key in made
  end

  @doc "The types that the `@Bean` methods of the `classes` return."
  @spec made(Java.t(), [Element.t()]) :: MapSet.t(String.t())
  def made(java, classes) do
    for class <- classes,
        method <- Java.methods(java, class),
        Beans.bean_method?(java, method),
        into: MapSet.new(),
        do: method.attributes["returns"]
  end

  defp concrete?(class) do
    access = class.attributes["access"] || []
    class.attributes["kind"] == "class" and "abstract" not in access
  end

  defp has_code?(method) do
    access = method.attributes["access"] || []
    "abstract" not in access and "static" not in access
  end

  @doc """
  The names of a class, its super classes and interfaces, as far as the
  artifact knows them, and the names of the first types outside it.
  """
  @spec supertypes(Java.t(), Element.t()) :: [String.t()]
  def supertypes(java, class) do
    for c <- Java.hierarchy(java, class),
        name <- [c.key, c.attributes["super"] | c.attributes["interfaces"] || []],
        is_binary(name),
        uniq: true,
        do: name
  end

  # The class of the object a call receives as its argument `index`, if a class of the
  # artifact.
  defp object_type(java, method, site, index) do
    type = object_type(method, Enum.at(site.details, index), Enum.at(site.arguments, index))
    if type != nil and Map.has_key?(java.types, type), do: type
  end

  @doc """
  The classes of the objects that a call of `method` receives: of one that it
  creates, or else the type of the field or parameter.
  """
  @spec object_types(Element.t(), map()) :: [String.t()]
  def object_types(method, site) do
    for {argument, i} <- Enum.with_index(site.arguments),
        type = object_type(method, Enum.at(site.details, i), argument),
        type != nil,
        do: type
  end

  defp object_type(_method, {:object, class}, _argument), do: class
  defp object_type(_method, _detail, [{:field, {_, _, type}}]), do: field_type(type)
  defp object_type(method, _detail, [{:parameter, i}]), do: parameter_type(method, i)
  defp object_type(_method, _detail, _argument), do: nil

  defp field_type(descriptor) do
    case Descriptor.field(descriptor) do
      {:ok, type} -> type
      :error -> nil
    end
  end

  defp parameter_type(method, i) do
    case Descriptor.method(method.attributes["descriptor"] || "") do
      {:ok, {params, _}} -> Enum.at(params, i)
      :error -> nil
    end
  end

  defp class_order(java, class) do
    case Java.find(java, Java.annotations(class), @order) do
      [a | _] -> a |> Java.values("value") |> Enum.find(&is_integer/1)
      [] -> nil
    end
  end

  defp strings(a, name), do: a |> Java.values(name) |> Enum.filter(&is_binary/1)

  defp classes(a, name) do
    for %{"class" => c} <- Java.values(a, name), is_binary(c), do: c
  end

  defp constant(a, name) do
    case Java.values(a, name) do
      [%{"constant" => c} | _] when is_binary(c) -> c
      _ -> nil
    end
  end

  defp unresolved(code, class, method, what) do
    Diagnostic.warning(
      code,
      "#{class.key}: #{Java.method_name(method)} registers #{what} that the code computes; " <>
        "nothing is linked",
      %{"source" => class.source, "item" => "artifact", "element" => class.id}
    )
  end

  defp warning(code, message, java, class),
    do:
      Diagnostic.warning(code, message, %{
        "source" => java.artifact.source,
        "item" => "artifact",
        "element" => class.id
      })
end

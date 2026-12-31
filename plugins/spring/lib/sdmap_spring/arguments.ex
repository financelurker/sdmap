# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapSpring.Arguments do
  @moduledoc """
  How Spring MVC gets the arguments of a handler method, and the code of
  the application that runs for it: `intercepts` links (`before`,
  `stage: handling`) to the handler method.

    * **Argument resolvers**: `resolveArgument` of the application's own
      `HandlerMethodArgumentResolver`s that `addArgumentResolvers` of a
      `WebMvcConfigurer` adds, for each parameter that they support. If
      `supportsParameter` asks for one type (`==`, `equals`,
      `isAssignableFrom`) or one annotation (`hasParameterAnnotation`,
      `getParameterAnnotation`), it is certain which these are. If it asks
      for several, each parameter that has one of them is possible. If it
      asks for anything else, so is each parameter that Spring does not
      resolve itself. Of several that fit, the first one resolves the
      parameter: one after another that is certain never runs.
    * **Converters**: `convert` of a `Converter<String, X>`, or `parse` of a
      `Formatter<X>` or `Parser<X>`, that is a bean in Spring Boot or that
      `addFormatters` of a `WebMvcConfigurer` adds, for each parameter of
      type `X`, also as the item of a collection or an array. It surely runs
      if it is the only one for `X` and the request must have the value, or
      the annotation has a `defaultValue`; otherwise it is heuristic.

  An annotation of Spring on the parameter (`@RequestParam`,
  `@RequestBody` …) tells where it comes from; no resolver of the
  application is asked then.

  A resolver whose class is not known gives the warning
  `unresolved_interceptor`.

  Spring gets one argument after the other, so what runs has a place: that
  of the first parameter it runs for, and for one parameter first the
  resolvers in the order of their configuration, then the converter.

  Resolvers and converters are looked up by the types and annotations of
  each parameter, so the work grows with the parameters. Only a resolver
  that asks for anything else is looked at for each of them, and gets up to
  one link per handler method.
  """

  alias SdmapJavaArchive.ClassFile
  alias SdmapJavaFlow.Constraints
  alias SdmapSdk.{Diagnostic, Element}
  alias SdmapSpring.{Java, WebAspects}

  @resolver "org.springframework.web.method.support.HandlerMethodArgumentResolver"
  @configurer "org.springframework.web.servlet.config.annotation.WebMvcConfigurer"
  # The interfaces of what makes an object of a text, with the method that does.
  @converters %{
    "org.springframework.core.convert.converter.Converter" => "convert",
    "org.springframework.format.Formatter" => "parse",
    "org.springframework.format.Parser" => "parse"
  }
  @registry "org.springframework.format.FormatterRegistry"
  @adding for owner <- [@registry, "org.springframework.core.convert.converter.ConverterRegistry"],
              name <- ~w(addConverter addFormatter addFormatterForFieldType addParser),
              do: {owner, name}
  @parameter "org.springframework.core.MethodParameter"
  @asks_annotation ~w(hasParameterAnnotation getParameterAnnotation)
  @simple_prefixes ~w(java.lang. java.math. java.time. java.net. java.util.concurrent.atomic.)
  @simple ~w(java.util.Date java.util.Locale java.util.UUID java.util.TimeZone java.util.Currency
             java.util.Optional java.nio.charset.Charset java.nio.file.Path
             java.util.regex.Pattern)
  # What makes a class of the artifact simple (`BeanUtils.isSimpleValueType`)
  # or resolved by its type, as a super type.
  @simple_supers ~w(java.lang.Enum java.lang.CharSequence java.lang.Number java.util.Date
                    java.time.temporal.Temporal java.time.ZoneId java.util.TimeZone)
  @resolved_supers ~w(java.security.Principal java.util.Map java.io.InputStream java.io.Reader
                      java.io.OutputStream java.io.Writer java.io.File
                      org.springframework.security.core.Authentication
                      org.springframework.web.context.request.WebRequest
                      org.springframework.validation.Errors org.springframework.ui.Model)
  # Annotations of Spring that do not say where a parameter comes from.
  @neutral ~w(org.springframework.validation. org.springframework.lang.
              org.springframework.format.)
  @resolved_prefixes ~w(org.springframework. jakarta.servlet. javax.servlet. java.io.
                        java.security. java.util.Map java.util.function. reactor.)
  @collections ~w(java.util.List java.util.Collection java.util.Set java.util.SortedSet
                  java.util.Iterable java.lang.Iterable java.util.ArrayList java.util.LinkedList
                  java.util.HashSet java.util.LinkedHashSet java.util.TreeSet)

  @web "org.springframework.web.bind.annotation."
  @body [@web <> "RequestBody", @web <> "RequestPart"]
  @entities ~w(org.springframework.http.HttpEntity org.springframework.http.RequestEntity)

  @typedoc """
  When code runs while Spring gets the arguments of a handler method: the
  parameter, from 0, what happens for it, in the order of `at/2`, and the
  place among others there.
  """
  @type place :: {non_neg_integer(), 0..5, non_neg_integer()}

  @typedoc """
  Code that runs before a handler method for one of its parameters: the
  method that runs, the handler method, whether it only may run, and when.
  """
  @type run :: {Element.t(), Element.t(), boolean(), place()}

  @typedoc """
  The first parameters of a handler method that Spring reads from the body of
  the request (`body`) and that it sets up a binder for (`bound`), or nil.
  """
  @type first :: %{body: non_neg_integer() | nil, bound: non_neg_integer() | nil}

  @doc "The interfaces of the converters that `runs/4` looks for."
  @spec converters() :: [String.t()]
  def converters, do: Map.keys(@converters)

  @doc "The place of what happens for the parameter `i`; `n` counts within it."
  @spec at(non_neg_integer(), :resolve | :read | :binder | :convert | :validate) :: place()
  def at(i, what, n \\ 0)
  def at(i, :resolve, n), do: {i, 0, n}
  def at(i, :read, n), do: {i, 1, n}
  def at(i, :binder, n), do: {i, 2, n}
  def at(i, :convert, n), do: {i, 3, n}
  def at(i, :validate, n), do: {i, 4, n}

  @doc """
  What runs for the parameters of the `handlers`, sorted, the first
  parameters of each handler by its id, and the warnings. `read` gives the
  bytes of a class.
  """
  @spec runs(Java.t(), [Element.t()], [Element.t()], WebAspects.reader()) ::
          {[run()], %{String.t() => first()}, [Diagnostic.t()]}
  def runs(java, classes, handlers, read) do
    {resolvers, warnings} = resolvers(java, classes, read)
    converters = converters(java, classes, read)

    index =
      for r <- resolvers, ask <- r.asks, key <- keys(java, ask), reduce: %{} do
        acc -> Map.update(acc, key, [r], &[r | &1])
      end

    # What runs for a parameter, and what Spring does for it.
    parameter = fn {{annotations, type, generic}, i} ->
      item = item(type, generic)
      given? = item == type and given?(java, annotations)

      converting =
        for {m, sure?} <- converters[item] || [],
            do: {m, not (sure? and given?), at(i, :convert)}

      resolving = resolving(java, index, annotations, type, i)
      {resolving ++ converting, kinds(java, annotations, type, generic, resolving)}
    end

    found =
      for h <- handlers,
          do: {h, java |> parameters(h) |> Enum.with_index() |> Enum.map(parameter)}

    runs =
      for {handler, parameters} <- found,
          {runs, _kinds} <- parameters,
          {method, heuristic, place} <- runs,
          reduce: %{} do
        # The parameters come in their order, so the first place stays.
        acc ->
          Map.update(acc, {method, handler}, {heuristic, place}, fn {h, p} ->
            {h and heuristic, p}
          end)
      end

    first =
      Map.new(found, fn {handler, parameters} ->
        {handler.id, %{body: first(parameters, :body), bound: first(parameters, :bound)}}
      end)

    {runs
     |> Enum.map(fn {{method, handler}, {heuristic, place}} ->
       {method, handler, heuristic, place}
     end)
     |> Enum.sort_by(fn {method, handler, _, _} -> {method.key, handler.key} end), first,
     warnings}
  end

  defp first(parameters, kind),
    do: Enum.find_index(parameters, fn {_runs, kinds} -> kind in kinds end)

  # Whether Spring reads a parameter from the body and whether it sets up a
  # binder for it. It does neither where a resolver of the application surely
  # gives it.
  defp kinds(java, annotations, type, generic, resolving) do
    body? = Enum.any?(@body, &Java.has?(java, annotations, &1))

    cond do
      Enum.any?(resolving, &(not elem(&1, 1))) -> []
      body? -> [:body, :bound]
      type in @entities -> [:body]
      bound?(java, annotations, []) or not resolved?(java, item(type, generic)) -> [:bound]
      true -> []
    end
  end

  # The parameters of a handler method, with the annotations that they have
  # there or in an interface.
  defp parameters(java, handler) do
    a = handler.attributes
    types = a["parameters"] || []
    generics = a["generic_parameters"] || types

    annotations =
      for m <- Constraints.declarations(java, handler),
          do: m.attributes["parameter_annotations"] || []

    for {{type, generic}, i} <- Enum.with_index(Enum.zip(types, generics)),
        do: {Enum.flat_map(annotations, &(Enum.at(&1, i) || [])), type, generic}
  end

  ## Argument resolvers

  # The resolvers that may resolve a parameter, up to the first that does.
  defp resolving(_java, index, _annotations, _type, _i) when index == %{}, do: []

  defp resolving(java, index, annotations, type, i) do
    case for key <- keys_of(java, annotations, type), r <- index[key] || [], do: {r, key} do
      [] ->
        []

      found ->
        resolved? = resolved?(java, type)

        found
        |> Enum.reject(fn {_r, key} ->
          (resolved? and is_atom(key)) or bound?(java, without(annotations, key), [])
        end)
        |> Enum.map(fn {r, key} -> {r, resolved? or r.conditional or not sure?(r, key)} end)
        |> Enum.sort_by(fn {r, heuristic} -> {r.place, heuristic} end)
        |> Enum.uniq_by(fn {r, _} -> r.place end)
        |> up_to_first(i)
    end
  end

  defp sure?(resolver, key), do: is_tuple(key) and match?([_], resolver.asks)

  # What resolvers can find in a parameter: its type, the super types and
  # its annotations.
  defp keys_of(java, annotations, type) do
    class = java.types[type]
    supers = if class, do: WebAspects.supertypes(java, class), else: [type]
    library = if Enum.any?(supers, &library?(java, &1)), do: [:library], else: []

    [{:type, type}, :other | library] ++
      Enum.map(supers, &{:super, &1}) ++ Enum.map(annotations, &{:annotation, &1["type"]})
  end

  # What a parameter has if `supportsParameter` holds for it. The super
  # types of a library's class are not known.
  defp keys(java, {:super, type} = ask),
    do: if(library?(java, type), do: [ask, :library], else: [ask])

  defp keys(java, {:below, type}) do
    supers = if class = java.types[type], do: WebAspects.supertypes(java, class), else: [type]
    Enum.map(supers, &{:type, &1})
  end

  defp keys(_java, ask), do: [ask]

  defp library?(java, type),
    do:
      String.contains?(type, ".") and not String.starts_with?(type, "java.") and
        not is_map_key(java.types, type)

  defp without(annotations, {:annotation, type}),
    do: Enum.reject(annotations, &(&1["type"] == type))

  defp without(annotations, _key), do: annotations

  # Those of one configuration class are asked in their order. The order of
  # several classes is not known.
  defp up_to_first([{%{place: {config, _}}, _} | _] = found, i) do
    if Enum.all?(found, fn {r, _} -> elem(r.place, 0) == config end) do
      {before, rest} = Enum.split_while(found, &elem(&1, 1))

      for {r, heuristic} <- before ++ Enum.take(rest, 1),
          do: {r.method, heuristic or before != [], at(i, :resolve, elem(r.place, 1))}
    else
      for {r, _} <- found, do: {r.method, true, at(i, :resolve)}
    end
  end

  defp up_to_first([], _i), do: []

  # The resolvers that a configuration adds, in their order, and the
  # warnings for those whose class is not known.
  defp resolvers(java, classes, read) do
    added =
      for class <- classes,
          @configurer in WebAspects.supertypes(java, class),
          method <- Java.methods(java, class),
          Java.method_name(method) == "addArgumentResolvers",
          m <- parsed(class, method, read, arguments: added_to()),
          {%{type: type}, i} <- Enum.with_index(m.arguments),
          do: {class, i, resolver_class(java, type)}

    resolvers =
      for {config, i, %Element{} = class} <- added,
          method = own(java, class, "resolveArgument"),
          method != nil do
        %{
          method: method,
          place: {config.key, i},
          conditional: config.key in java.conditional,
          asks: asks(java, own(java, class, "supportsParameter"), read)
        }
      end

    {resolvers, for({config, _, nil} <- added, do: warning(config))}
  end

  defp added_to, do: for(name <- ~w(add addAll addFirst addLast), do: {"java.util.List", name})

  defp resolver_class(java, {_, type}) do
    class = java.types[type]
    if class != nil and @resolver in WebAspects.supertypes(java, class), do: class
  end

  defp resolver_class(_java, nil), do: nil

  # What `supportsParameter` asks for, `[:other]` if it is not only the type
  # and the annotations of the parameter.
  defp asks(_java, nil, _read), do: [:other]

  defp asks(java, method, read) do
    with [m] <- parsed(Java.owner(java, method), method, read, []),
         [_ | _] = asks <- asked(m.sequence, []),
         true <- match?([_, _ | _], asks) or holds?(method) do
      asks
    else
      _ -> [:other]
    end
  end

  defp asked([], asks), do: Enum.uniq(asks)

  defp asked([{:class, type}, {:call, {@parameter, name, _}} | rest], asks)
       when name in @asks_annotation,
       do: asked(rest, [{:annotation, type} | asks])

  defp asked([{:class, type}, {:call, {@parameter, "getParameterType", _}} | rest], asks) do
    case rest do
      [{:call, {"java.lang.Class", "isAssignableFrom", _}} | rest] ->
        asked(rest, [{:super, type} | asks])

      _ ->
        asked(after_equals(rest), [{:type, type} | asks])
    end
  end

  defp asked([{:call, {@parameter, "getParameterType", _}}, {:class, type} | rest], asks) do
    case rest do
      [{:call, {"java.lang.Class", "isAssignableFrom", _}} | rest] ->
        asked(rest, [{:below, type} | asks])

      _ ->
        asked(after_equals(rest), [{:type, type} | asks])
    end
  end

  defp asked(_sequence, _asks), do: nil

  defp after_equals([{:call, {_, "equals", _}} | rest]), do: rest
  defp after_equals(rest), do: rest

  # Whether a method that asks once returns the answer, not its opposite.
  defp holds?(method) do
    returns =
      for %{"kind" => "return"} = n <- get_in(method.attributes, ["control_flow", "nodes"]) || [],
          do: n

    case returns do
      [%{"text" => text}] ->
        not String.starts_with?(text, "!") and text =~ ~r/ == (?!null)| != null/

      [%{"value" => %{"node" => _}}] ->
        true

      _ ->
        false
    end
  end

  defp parsed(class, method, read, opts) do
    with {:ok, bytes} <- read.(class),
         {:ok, parsed} <- ClassFile.parse(bytes, opts) do
      Enum.filter(parsed.methods, &("#{class.key}##{&1.name}#{&1.descriptor}" == method.key))
    else
      _ -> []
    end
  end

  # The nearest method of that name with code, not a bridge to it.
  defp own(java, class, name) do
    Enum.find_value(Java.super_classes(java, class), fn c ->
      Enum.find(Java.methods(java, c), fn m ->
        access = m.attributes["access"] || []

        Java.method_name(m) == name and "abstract" not in access and "bridge" not in access
      end)
    end)
  end

  defp warning(config) do
    Diagnostic.warning(
      :unresolved_interceptor,
      "#{config.key}: addArgumentResolvers registers a resolver whose class is not known; " <>
        "nothing is linked",
      %{"source" => config.source, "item" => "artifact", "element" => config.id}
    )
  end

  ## Converters

  # The methods that make an object of a text, by its type, each with whether it surely
  # is the one that does.
  defp converters(java, classes, read) do
    found =
      for class <- classes,
          type <- class.attributes["generic_interfaces"] || [],
          {target, name} <- converting(Java.type_arguments(type)),
          method = own(java, class, name),
          method != nil,
          do: {class, target, method}

    if found == [] do
      %{}
    else
      boot? = WebAspects.boot?(java, classes)
      made = WebAspects.made(java, classes)
      added = added_converters(java, classes, read)

      for {class, target, method} <- found,
          (boot? and WebAspects.bean?(java, made, class)) or class.key in added do
        {target, {method, class.key not in java.conditional}}
      end
      |> Enum.uniq()
      |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
      |> Map.new(fn {target, same} ->
        {target, for({m, sure?} <- same, do: {m, sure? and match?([_], same)})}
      end)
    end
  end

  defp converting({interface, ["java.lang.String", target]})
       when is_map_key(@converters, interface),
       do: [{target, @converters[interface]}]

  defp converting({interface, [target]}) when is_map_key(@converters, interface),
    do: [{target, @converters[interface]}]

  defp converting(_type), do: []

  # The classes that a configuration adds in `addFormatters`.
  defp added_converters(java, classes, read) do
    for class <- classes,
        @configurer in WebAspects.supertypes(java, class),
        method <- Java.methods(java, class),
        Java.method_name(method) == "addFormatters",
        m <- parsed(class, method, read, addresses: @adding),
        site <- m.addresses,
        type <- WebAspects.object_types(method, site),
        into: MapSet.new(),
        do: type
  end

  # Whether the request must have the value of a parameter, or Spring has one for it.
  @given ~w(PathVariable RequestParam RequestHeader CookieValue MatrixVariable)
  defp given?(java, annotations) do
    Enum.any?(@given, fn name ->
      Enum.any?(Java.find(java, annotations, @web <> name), fn a ->
        Java.values(a, "required") != [false] or Java.values(a, "defaultValue") != []
      end)
    end)
  end

  ## Parameters

  @doc """
  Whether Spring binds a parameter as a model attribute without
  `@ModelAttribute`: no other annotation binds it, and its type is neither
  simple nor one that Spring resolves otherwise.
  """
  @spec implicit?(Java.t(), [map()], String.t(), String.t() | nil) :: boolean()
  def implicit?(java, annotations, type, generic) do
    not bound?(java, annotations, []) and not simple?(java, type) and
      not resolved?(java, item(type, generic))
  end

  # Whether an annotation, or one on the artifact's own annotation class,
  # tells Spring where the parameter comes from.
  defp bound?(java, annotations, seen) do
    Enum.any?(annotations, fn %{"type" => type} ->
      own = java.types[type]

      (String.starts_with?(type, "org.springframework.") and
         not String.starts_with?(type, @neutral)) or
        (own != nil and type not in seen and bound?(java, Java.annotations(own), [type | seen]))
    end)
  end

  defp simple?(java, type) do
    type = component(type)

    type in ~w(boolean byte char short int long float double) or type in @simple or
      String.starts_with?(type, @simple_prefixes) or extends?(java, type, @simple_supers)
  end

  defp resolved?(java, type),
    do: String.starts_with?(type, @resolved_prefixes) or extends?(java, type, @resolved_supers)

  defp extends?(java, type, supers) do
    class = java.types[type]
    class != nil and Enum.any?(WebAspects.supertypes(java, class), &(&1 in supers))
  end

  @doc "The type of the items of an array, any other type itself."
  @spec component(String.t()) :: String.t()
  def component(type), do: String.replace_suffix(type, "[]", "")

  @doc "Whether a type is a collection that Spring fills."
  @spec collection?(String.t()) :: boolean()
  def collection?(type), do: type in @collections

  # The type itself, or that of the items of an array or collection, such
  # as `MultipartFile` in a list.
  defp item(type, generic) do
    case type in @collections and Java.type_arguments(generic || type) do
      {_, [item]} -> item
      _ -> component(type)
    end
  end
end

# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapSpring.Advisors do
  @moduledoc """
  The advice of `Advisor` beans, for `SdmapSpring.Aop`: those that `@Bean`
  methods and Spring XML build, and classes of the application's own, read
  with `SdmapSpring.BuiltObjects`.

  The advice is an object of a type of Spring's AOP API
  (`SdmapSpring.XmlAop.api/2`) or a lambda. The pointcut is a tree of:

    * `{:expression, text}`: AspectJ's language (`AspectJExpressionPointcut`,
      `AspectJExpressionPointcutAdvisor`);
    * `{:beans, names}`: names of beans, with `*`;
    * `{:names, names}`: names of methods, with `*` (`NameMatch…`);
    * `{:regexp, patterns, excluded}`: matched with the name of the class
      and the method (`Regexp…`, `JdkRegexpMethodPointcut`);
    * `{:class_annotation, type, inherited}` and `{:method_annotation, …}`
      (`AnnotationMatchingPointcut`);
    * `{:and, a, b}` and `{:or, a, b}` (`ComposablePointcut`, `Pointcuts`);
    * `:all`: every method, as without a pointcut;
    * `{:code, name}`: code that decides (`matches`), or that computes the
      pointcut. Every method is possible.
  """

  alias SdmapAspectJ.TypePattern
  alias SdmapJavaFlow.Classes
  alias SdmapSdk.Element

  alias SdmapSpring.{
    Beans,
    BuiltObjects,
    Conditions,
    HandMadeProxies,
    Java,
    Proxied,
    Registrations,
    WebAspects,
    XmlAop
  }

  @aop "org.springframework.aop."
  @interceptor "org.aopalliance.intercept.MethodInterceptor"
  @support @aop <> "support."
  @annotation @support <> "annotation.AnnotationMatchingPointcut"
  @names ~w(<init> setPointcut setAdvice setAdviceBeanName setOrder setExpression setMappedName
            setMappedNames addMethodName setPattern setPatterns setExcludedPattern
            setExcludedPatterns setClassFilter union intersection forClassAnnotation
            forMethodAnnotation setProxyTargetClass)
  @creators [
    @aop <> "framework.autoproxy.DefaultAdvisorAutoProxyCreator",
    @aop <> "aspectj.autoproxy.AspectJAwareAdvisorAutoProxyCreator",
    @aop <> "aspectj.annotation.AnnotationAwareAspectJAutoProxyCreator"
  ]

  @typedoc "A pointcut (see the module documentation)."
  @type pointcut ::
          {:expression, String.t()}
          | {:beans | :names, [String.t()]}
          | {:regexp, [String.t()], [String.t()]}
          | {:class_annotation | :method_annotation, String.t(), boolean()}
          | {:and | :or, pointcut(), pointcut()}
          | :all
          | {:code, String.t()}

  @typedoc "Where a bean is made, a class or a file, and its name."
  @type place :: {Element.t() | String.t(), String.t() | nil}

  @typedoc """
  What `read/4` finds: the advice as `SdmapSpring.XmlAop` gives it, with the
  `pointcut` as a tree and as text in `expression`, of `advisors` that are
  applied to all beans, with their `places`, and `by_hand`
  (`SdmapSpring.HandMadeProxies`); `problems` of both as `{place, message}`,
  those with a computed pointcut as `computed`; the kind of proxy of a bean
  that creates proxies for all advisors; the `interceptors`, which are
  no advice before an advisor or a proxy has them, with their methods; and
  the beans `proxied`, with what the proxies made by hand tell about them.
  """
  @type found :: %{
          proxied: Proxied.t(),
          advisors: [map()],
          by_hand: [map()],
          problems: [{place(), String.t()}],
          computed: [{place(), String.t()}],
          places: [place()],
          creator: :class | :jdk | nil,
          interceptors: [{place(), [String.t()]}]
        }

  @nothing %{
    advisors: [],
    by_hand: [],
    problems: [],
    computed: [],
    places: [],
    creator: nil,
    interceptors: []
  }

  @doc "The advice of the advisors and of the proxies made by hand among the beans."
  @spec read(Java.t(), [Element.t()], Proxied.t(), WebAspects.reader()) :: found()
  def read(java, classes, proxied, read) do
    methods = made(java, classes)
    own = for c <- Proxied.classes(proxied), kind = kind(java, c.key), do: {kind, c}
    xml = in_xml(java)

    if methods == [] and own == [] and xml == [] do
      Map.put(@nothing, :proxied, proxied)
    else
      # Its own classes may be pointcuts and advisors, too.
      parts = Enum.filter(classes, &String.starts_with?(&1.attributes["super"] || "", @aop))
      building = Enum.map(methods ++ own, &elem(&1, 1)) ++ parts
      names = @names ++ HandMadeProxies.setters()
      ctx = BuiltObjects.context(java, classes, proxied, {Enum.uniq(building), names}, read)
      ctx |> objects(methods, own, xml) |> found(ctx, proxied)
    end
  end

  # The `@Bean` methods for the proxies, each with its class.
  defp made(java, classes) do
    for c <- classes,
        m <- Java.methods(java, c),
        Beans.bean_method?(java, m),
        kind = kind(java, m.attributes["returns"]) || (HandMadeProxies.makes?(m) && :proxy),
        do: {kind, c, m}
  end

  # An interceptor there is also among the beans.
  defp in_xml(java) do
    for {_, %{name: "bean", attrs: %{"class" => class}}, _} = bean <- java.xml_aop,
        kind = kind(java, class),
        kind != :interceptor,
        do: {kind, bean}
  end

  # What a class of a bean is for the proxies.
  defp kind(java, type) do
    cond do
      type in @creators or advisor?(java, type) -> :advisor
      HandMadeProxies.type?(type) -> :proxy
      interceptor?(java, type) -> :interceptor
      true -> nil
    end
  end

  # Each as its kind, its place, and whether it is only possible.
  defp objects(ctx, methods, own, xml) do
    in_xml = MapSet.new(xml, fn {_, {_, e, _}} -> e.attrs["class"] end)

    Enum.map(methods, fn {kind, c, m} ->
      # The object behind a proxy made by hand is there only with the proxy.
      conditional? = kind != :proxy and Conditions.of_bean(ctx.java, c, m) != []
      {kind, {c, Registrations.bean_name(m)}, BuiltObjects.returned(ctx, m), conditional?}
    end) ++
      for {kind, c} <- own, c.key not in in_xml do
        {kind, {c, nil}, BuiltObjects.of_class(ctx, c), c.key in ctx.java.conditional}
      end ++
      Enum.map(xml, fn {kind, {file, e, conditional?}} ->
        {kind, {file, e.attrs["id"] || e.attrs["class"]}, BuiltObjects.of_xml(ctx, e),
         conditional?}
      end)
  end

  defp found(objects, ctx, proxied) do
    {creators, objects} = Enum.split_with(objects, fn {_, _, object, _} -> creator?(object) end)

    of =
      Map.merge(%{proxy: [], advisor: [], interceptor: []}, Enum.group_by(objects, &elem(&1, 0)))

    proxied = Proxied.refined(proxied, ctx.java, wrapped(ctx, of.proxy))
    ctx = Map.put(ctx, :names, names(proxied))
    {by_hand, unknown, used} = by_hand(ctx, of.proxy)
    advisors = Enum.map(of.advisor, fn {_, place, o, c?} -> {place, advised(ctx, o, c?)} end)

    %{
      proxied: proxied,
      advisors: Enum.flat_map(advisors, &elem(&1, 1)),
      by_hand: by_hand,
      problems: unknown ++ without_advice(advisors),
      computed: computed(advisors),
      # Those that a proxy names need no other to be applied.
      places: advisors |> Enum.map(&elem(&1, 0)) |> Enum.reject(&(elem(&1, 1) in used)),
      creator: proxies(creators),
      interceptors:
        Enum.map(of.interceptor, fn {_, place, object, _} ->
          {place, Enum.map(advice_methods(ctx.java, object), & &1.method.id)}
        end)
    }
  end

  # The classes of the objects behind the proxies, by the names of the beans.
  defp wrapped(ctx, proxies) do
    for {_, {_, name}, object, _} <- proxies,
        class = HandMadeProxies.object(ctx, object),
        into: %{},
        do: {name, class}
  end

  # The names of the beans of each class, by its key.
  defp names(proxied) do
    for(%{kind: :class} = b <- proxied.beans, {name, _} <- b.names, do: {b.class.key, name})
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
  end

  defp without_advice(advisors),
    do: for({place, []} <- advisors, do: {place, "has an advice that is not known"})

  defp computed(advisors) do
    for {place, [%{pointcut: pointcut} | _]} <- advisors, computed?(pointcut) do
      {place, "has a pointcut that the code computes; its advice is possible at every bean"}
    end
  end

  defp by_hand(ctx, proxies) do
    read =
      for {_, {_, name} = place, object, conditional?} <- proxies do
        {advices, problems, used} =
          HandMadeProxies.read(ctx, name, object, &advised(ctx, &1, conditional?))

        advices = for a <- advices, do: %{a | expression: print(a.pointcut)}
        {advices, Enum.map(problems, &{place, &1}), used}
      end

    {
      Enum.flat_map(read, &elem(&1, 0)),
      Enum.flat_map(read, &elem(&1, 1)),
      read |> Enum.flat_map(&elem(&1, 2)) |> MapSet.new()
    }
  end

  # Whether a type is an advisor: one of Spring's AOP, or a class below one.
  defp advisor?(java, type) do
    case java.types[type || ""] do
      nil -> library_advisor?(type)
      class -> Enum.any?(WebAspects.supertypes(java, class), &library_advisor?/1)
    end
  end

  defp library_advisor?(type),
    do: is_binary(type) and String.starts_with?(type, @aop) and String.ends_with?(type, "Advisor")

  # Its own types too, whatever they are called.
  defp interceptor?(java, type) do
    type == @interceptor or
      (is_map_key(java.types, type) and
         @interceptor in WebAspects.supertypes(java, java.types[type]))
  end

  defp creator?({:built, class, _calls}), do: class in @creators
  defp creator?(_object), do: false

  defp proxies([]), do: nil

  defp proxies(creators) do
    class? = fn {_, _, {:built, _, calls}, _} ->
      BuiltObjects.true?(calls, "setProxyTargetClass")
    end

    if Enum.any?(creators, class?), do: :class, else: :jdk
  end

  ## An advisor

  # The advice that an advisor has, or that an interceptor is.
  defp advised(ctx, {:built, class, calls} = object, conditional?) do
    if advisor?(ctx.java, class) do
      advice = advice_of(ctx, class, calls)
      pointcut = pointcut_of(ctx, class, calls)

      order =
        case BuiltObjects.last(calls, ["setOrder"]) do
          {:int, n} -> n
          {:text, text} -> XmlAop.integer(text)
          _ -> nil
        end

      ctx
      |> BuiltObjects.object(advice || :unknown)
      |> advices(ctx, pointcut, order, conditional?)
    else
      advices(object, ctx, :all, nil, conditional?)
    end
  end

  defp advised(ctx, object, conditional?), do: advices(object, ctx, :all, nil, conditional?)

  defp advices(object, ctx, pointcut, order, conditional?) do
    for advice <- advice_methods(ctx.java, object) do
      Map.merge(advice, %{
        expression: print(pointcut),
        pointcut: pointcut,
        returning: nil,
        arg_names: nil,
        order: order,
        conditional: conditional?
      })
    end
  end

  defp computed?({op, a, b}) when op in [:and, :or], do: computed?(a) or computed?(b)
  defp computed?(pointcut), do: pointcut == {:code, nil}

  # The advice is the last argument of a constructor, unless it is set.
  defp advice_of(ctx, class, calls) do
    given =
      for {"<init>", arguments} <- calls,
          argument = List.last(arguments),
          object?(argument),
          do: argument

    case BuiltObjects.last(calls, ["setAdvice", "setAdviceBeanName"]) do
      {:text, name} -> {:ref, name}
      nil -> List.last(given) || overridden(ctx, class, "getAdvice")
      argument -> argument
    end
  end

  # What a getter of a class of the application returns.
  defp overridden(ctx, class, name) do
    with %Element{} = class <- ctx.java.types[class],
         [m | _] <-
           for(
             c <- Java.hierarchy(ctx.java, class),
             m <- Java.methods(ctx.java, c),
             Java.method_name(m) == name and "abstract" not in (m.attributes["access"] || []),
             "bridge" not in (m.attributes["access"] || []),
             do: m
           ),
         [value] <- returns(m) do
      {:origin, {m, nil}, value}
    else
      _ -> nil
    end
  end

  defp returns(method) do
    for %{"kind" => "return", "value" => value} <-
          get_in(method.attributes, ["control_flow", "nodes"]) || [],
        do: value
  end

  defp object?({kind, _}) when kind in [:xml, :ref], do: true
  defp object?({:origin, _, _}), do: true
  defp object?(_argument), do: false

  defp advice_methods(java, {:built, class, _calls}) do
    case java.types[class] do
      nil -> []
      class -> XmlAop.api(java, class)
    end
  end

  defp advice_methods(java, {:lambda, function}) do
    phase =
      case Enum.reverse(function.attributes["parameters"] || []) do
        ["org.aopalliance.intercept.MethodInvocation" | _] ->
          "around"

        ["java.lang.Object", "java.lang.Object[]", "java.lang.reflect.Method"] ->
          "before"

        ["java.lang.Object", "java.lang.Object[]", "java.lang.reflect.Method" | _] ->
          "after_returning"

        _ ->
          nil
      end

    if phase,
      do: [%{aspect: Java.owner(java, function), method: function, phase: phase}],
      else: []
  end

  defp advice_methods(_java, _object), do: []

  ## Pointcuts

  # An advisor has its pointcut built in, or holds one.
  defp pointcut_of(ctx, class, calls) do
    cond do
      expression = BuiltObjects.last(calls, ["setExpression"]) -> expression(expression)
      class?(ctx, class, "NameMatchMethodPointcutAdvisor") -> by_name(ctx, calls)
      class?(ctx, class, "RegexpMethodPointcutAdvisor") -> regexp(calls)
      own = matches(ctx, class) -> own
      true -> held(ctx, class, calls)
    end
  end

  defp held(ctx, class, calls) do
    given = for {"<init>", [pointcut, _advice]} <- calls, do: pointcut

    held =
      BuiltObjects.last(calls, ["setPointcut"]) || List.last(given) ||
        overridden(ctx, class, "getPointcut")

    cond do
      held -> given(ctx, held)
      ctx.java.types[class] -> {:code, nil}
      true -> :all
    end
  end

  # Whether the class is one of Spring's or below it.
  defp class?(ctx, class, name) do
    type = @support <> name

    class == type or
      (ctx.java.types[class] != nil and
         type in WebAspects.supertypes(ctx.java, ctx.java.types[class]))
  end

  defp expression({:text, text}), do: {:expression, text}
  defp expression(_argument), do: {:code, nil}

  defp pointcut({:static, name, arguments}, ctx) do
    case {name, arguments} do
      {@annotation <> "#forClassAnnotation", [{:class, type}]} ->
        {:class_annotation, type, false}

      {@annotation <> "#forMethodAnnotation", [{:class, type}]} ->
        {:method_annotation, type, false}

      {@support <> "Pointcuts#union", [a, b]} ->
        {:or, given(ctx, a), given(ctx, b)}

      {@support <> "Pointcuts#intersection", [a, b]} ->
        {:and, given(ctx, a), given(ctx, b)}

      {@support <> "Pointcuts#GETTERS", []} ->
        {:regexp, [".*[.]get[^.]*"], []}

      {@support <> "Pointcuts#SETTERS", []} ->
        {:regexp, [".*[.]set[^.]*"], []}

      {@aop <> "Pointcut#TRUE", []} ->
        :all

      _ ->
        {:code, nil}
    end
  end

  defp pointcut({:built, class, calls}, ctx) do
    case class do
      @aop <> "aspectj.AspectJExpressionPointcut" ->
        calls |> BuiltObjects.last(["setExpression"]) |> expression()

      @annotation ->
        annotations(calls)

      @support <> "ComposablePointcut" ->
        composed(ctx, calls)

      _ ->
        pointcut(ctx, class, calls)
    end
  end

  defp pointcut(_object, _ctx), do: {:code, nil}

  defp pointcut(ctx, class, calls) do
    cond do
      own = matches(ctx, class) -> own
      class?(ctx, class, "NameMatchMethodPointcut") -> by_name(ctx, calls)
      class?(ctx, class, "JdkRegexpMethodPointcut") -> regexp(calls)
      true -> {:code, nil}
    end
  end

  # The `matches` of a class of the application decides.
  defp matches(ctx, class) do
    with %Element{} = own <- ctx.java.types[class],
         %Element{} = c <-
           Enum.find(Java.hierarchy(ctx.java, own), fn c ->
             Enum.any?(Java.methods(ctx.java, c), &(Java.method_name(&1) == "matches"))
           end),
         do: {:code, c.key <> ".matches"}
  end

  defp given(ctx, argument), do: ctx |> BuiltObjects.object(argument) |> pointcut(ctx)

  # A filter for classes narrows it further, by code.
  defp by_name(ctx, calls) do
    names =
      calls
      |> BuiltObjects.texts(~w(setMappedName setMappedNames addMethodName))
      |> texts_as(&{:names, &1})

    case BuiltObjects.last(calls, ["setClassFilter"]) do
      nil -> names
      filter -> {:and, names, given(ctx, filter)}
    end
  end

  defp regexp(calls) do
    given = for {"<init>", [patterns, _advice]} <- calls, do: {"setPatterns", [patterns]}
    excluded = BuiltObjects.texts(calls, ~w(setExcludedPattern setExcludedPatterns))

    case texts_as(BuiltObjects.texts(given ++ calls, ~w(setPattern setPatterns)), & &1) do
      {:code, _} = unknown -> unknown
      _ when excluded == nil -> {:code, nil}
      patterns -> {:regexp, patterns, excluded}
    end
  end

  defp texts_as(nil, _make), do: {:code, nil}
  defp texts_as(texts, make), do: make.(texts)

  defp annotations(calls) do
    case for({"<init>", arguments} <- calls, do: arguments) do
      [[{:class, type}]] -> {:class_annotation, type, false}
      [[{:class, type}, {:int, inherited}]] -> {:class_annotation, type, inherited == 1}
      [[class, method]] -> both(class, method, false)
      [[class, method, {:int, inherited}]] -> both(class, method, inherited == 1)
      _ -> {:code, nil}
    end
  end

  defp both({:class, class}, {:class, method}, inherited),
    do: {:and, {:class_annotation, class, inherited}, {:method_annotation, method, inherited}}

  defp both({:origin, _, %{"constant" => "null"}}, {:class, method}, inherited),
    do: {:method_annotation, method, inherited}

  defp both(_class, _method, _inherited), do: {:code, nil}

  defp composed(ctx, calls) do
    Enum.reduce(calls, {:code, nil}, fn
      {"<init>", []}, _before -> :all
      {"<init>", [one]}, _before -> given(ctx, one)
      {"<init>", [one, two]}, _before -> {:and, given(ctx, one), given(ctx, two)}
      {"union", [one]}, before -> {:or, before, given(ctx, one)}
      {"intersection", [one]}, before -> {:and, before, given(ctx, one)}
      _call, before -> before
    end)
  end

  @doc """
  A part of a pointcut, read once for `select/4`: its names and regular
  expressions. Java's regular expressions mostly mean the same here; one
  that is none here is possible everywhere.
  """
  @spec prepare(pointcut()) :: term()
  def prepare({kind, names}) when kind in [:beans, :names] do
    {patterns, exact} = Enum.split_with(names, &String.contains?(&1, "*"))
    {kind, {MapSet.new(exact), Enum.map(patterns, &TypePattern.glob/1)}}
  end

  def prepare({:regexp, patterns, excluded}),
    do: {:regexp, compiled(patterns), compiled(excluded)}

  def prepare(pointcut), do: pointcut

  @doc """
  The methods of a target that a pointcut selects, as `SdmapSpring.Aop` has
  them, each with its outcome; `expressions` selects those of an AspectJ
  pointcut, which the tree holds as `{:prepared, pointcut}`. The other
  parts are those of `prepare/1`.
  """
  @spec select(term(), map(), Java.t(), (term() -> [{term(), term()}])) :: [{term(), term()}]
  def select({:and, a, b}, target, java, expressions) do
    others = b |> select(target, java, expressions) |> Map.new()

    for {m, outcome} <- select(a, target, java, expressions), other = others[m] do
      {m, if(outcome == :yes, do: other, else: outcome)}
    end
  end

  def select({:or, a, b}, target, java, expressions) do
    found = a |> select(target, java, expressions) |> Map.new()
    others = b |> select(target, java, expressions) |> Map.new()
    all = Map.merge(found, others, fn _m, x, y -> if x == :yes, do: x, else: y end)
    for m <- target.methods, outcome = all[m], do: {m, outcome}
  end

  # Possible where not every bean that the target may be has such a name.
  def select({:beans, names}, target, _java, _expressions) do
    case for {name, sure?} <- target.names, named?(names, name), do: sure? do
      [] ->
        []

      found ->
        sure? = length(found) == length(target.names) and Enum.all?(found)
        Enum.map(target.methods, &{&1, if(sure?, do: :yes, else: :maybe)})
    end
  end

  def select({:names, names}, target, _java, _expressions) do
    for {_, declared, _} = m <- target.methods,
        named?(names, Java.method_name(declared)),
        do: {m, :yes}
  end

  def select({:regexp, patterns, excluded}, target, _java, _expressions)
      when patterns == nil or excluded == nil,
      do: Enum.map(target.methods, &{&1, :maybe})

  def select({:regexp, patterns, excluded}, target, _java, _expressions) do
    for {_, declared, _} = m <- target.methods,
        Enum.any?(names_of(target, declared), &(any?(patterns, &1) and not any?(excluded, &1))),
        do: {m, :yes}
  end

  def select({:class_annotation, type, inherited?}, target, java, _expressions) do
    found? =
      if inherited?,
        do:
          Enum.any?(
            Java.hierarchy(java, target.class),
            &Java.has?(java, Java.annotations(&1), type)
          ),
        else: annotated?(target.class, type)

    if found?, do: Enum.map(target.methods, &{&1, :yes}), else: []
  end

  def select({:method_annotation, type, inherited?}, target, java, _expressions) do
    for {_, declared, _} = m <- target.methods,
        if(inherited?,
          do:
            Enum.any?(
              [declared | Classes.overridden(java, declared)],
              &Java.has?(java, Java.annotations(&1), type)
            ),
          else: annotated?(declared, type)
        ),
        do: {m, :yes}
  end

  def select(:all, target, _java, _expressions), do: Enum.map(target.methods, &{&1, :yes})
  def select({:code, _}, target, _java, _expressions), do: Enum.map(target.methods, &{&1, :maybe})
  def select({:prepared, pointcut}, _target, _java, expressions), do: expressions.(pointcut)

  defp named?({exact, patterns}, name),
    do: name in exact or Enum.any?(patterns, &TypePattern.glob?(&1, name))

  defp any?(patterns, name), do: Enum.any?(patterns, &(name =~ &1))

  # The method's name with that of the bean's class, and of its own.
  defp names_of(target, method) do
    [owner | _] = String.split(method.key, "#", parts: 2)

    for class <- Enum.uniq([target.class.key, owner]),
        do: class <> "." <> Java.method_name(method)
  end

  defp annotated?(element, type), do: Enum.any?(Java.annotations(element), &(&1["type"] == type))

  defp compiled(patterns) do
    compiled =
      for p <- patterns, {:ok, regex} <- [Regex.compile("\\A(?:" <> p <> ")\\z")], do: regex

    if length(compiled) == length(patterns), do: compiled
  end

  @doc "The pointcut as text, or nil for one that says nothing."
  @spec print(pointcut()) :: String.t() | nil
  def print({:expression, text}), do: text
  def print({:beans, names}), do: Enum.map_join(names, " || ", &"bean(#{&1})")
  def print({:names, names}), do: Enum.join(names, ", ")
  def print({:regexp, patterns, _excluded}), do: Enum.join(patterns, ", ")
  def print({:code, name}), do: name
  def print(:all), do: nil
  def print({kind, type, _}) when kind in [:class_annotation, :method_annotation], do: "@" <> type

  def print({op, a, b}) do
    case Enum.filter([print(a), print(b)], & &1) do
      [] -> nil
      texts -> Enum.join(texts, " #{op} ")
    end
  end
end

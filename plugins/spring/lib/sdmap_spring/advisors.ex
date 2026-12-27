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
  alias SdmapSpring.{Beans, BuiltObjects, Java, Proxied, WebAspects, XmlAop}

  @aop "org.springframework.aop."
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
          | {:names, [String.t()]}
          | {:regexp, [String.t()], [String.t()]}
          | {:class_annotation | :method_annotation, String.t(), boolean()}
          | {:and | :or, pointcut(), pointcut()}
          | :all
          | {:code, String.t()}

  @typedoc """
  What `read/4` finds: the advice as `SdmapSpring.XmlAop` gives it, with the
  `pointcut` as a tree and as text in `expression`; `problems` as `{place,
  code, message}`; the `places` of all advisors, each a class or a file,
  with the name there; and the kind of proxy of a bean that creates proxies
  for all advisors.
  """
  @type found :: %{
          advices: [map()],
          problems: [{Element.t() | String.t(), atom(), String.t()}],
          places: [{Element.t() | String.t(), String.t() | nil}],
          creator: :class | :jdk | nil
        }

  @doc "The advice of the advisors among the beans."
  @spec read(Java.t(), [Element.t()], Proxied.t(), WebAspects.reader()) :: found()
  def read(java, classes, proxied, read) do
    methods = for c <- classes, m <- Java.methods(java, c), builds?(java, m), do: {c, m}
    own = Enum.filter(Proxied.classes(proxied), &advisor?(java, &1.key))
    xml = Enum.filter(java.xml_aop, fn {_, e, _} -> e.name == "bean" and xml?(java, e) end)

    if methods == [] and own == [] and xml == [] do
      %{advices: [], problems: [], places: [], creator: nil}
    else
      # Its own classes may be pointcuts and advisors, too.
      parts = Enum.filter(classes, &String.starts_with?(&1.attributes["super"] || "", @aop))
      building = Enum.uniq(Enum.map(methods, &elem(&1, 0)) ++ own ++ parts)
      ctx = BuiltObjects.context(java, classes, proxied, {building, @names}, read)
      ctx |> objects(methods, own, xml) |> found(ctx)
    end
  end

  # Each with its place, and whether it is only possible.
  defp objects(ctx, methods, own, xml) do
    in_xml = MapSet.new(xml, fn {_, e, _} -> e.attrs["class"] end)
    own = Enum.reject(own, &(&1.key in in_xml))

    Enum.map(methods, fn {c, m} ->
      {{c, Java.method_name(m)}, BuiltObjects.returned(ctx, m), false}
    end) ++
      Enum.map(own, &{{&1, nil}, BuiltObjects.of_class(ctx, &1), false}) ++
      Enum.map(xml, fn {file, e, conditional?} ->
        {{file, e.attrs["id"] || e.attrs["class"]}, BuiltObjects.of_xml(ctx, e), conditional?}
      end)
  end

  defp found(objects, ctx) do
    {creators, advisors} = Enum.split_with(objects, fn {_, object, _} -> creator?(object) end)
    {advices, problems} = advisors |> Enum.map(&advisor(ctx, &1)) |> Enum.unzip()

    %{
      advices: List.flatten(advices),
      problems: List.flatten(problems),
      places: for({place, _, _} <- advisors, do: place),
      creator: proxies(for {_, {:built, _, calls}, _} <- creators, do: calls)
    }
  end

  defp builds?(java, method) do
    type = method.attributes["returns"]
    Beans.bean_method?(java, method) and (type in @creators or advisor?(java, type))
  end

  defp xml?(java, %{attrs: %{"class" => class}}), do: class in @creators or advisor?(java, class)
  defp xml?(_java, _bean), do: false

  # Whether a type is an advisor: one of Spring's AOP, or a class below one.
  defp advisor?(java, type) do
    case java.types[type || ""] do
      nil -> library_advisor?(type)
      class -> Enum.any?(WebAspects.supertypes(java, class), &library_advisor?/1)
    end
  end

  defp library_advisor?(type),
    do: is_binary(type) and String.starts_with?(type, @aop) and String.ends_with?(type, "Advisor")

  defp creator?({:built, class, _calls}), do: class in @creators
  defp creator?(_object), do: false

  defp proxies([]), do: nil

  defp proxies(creators) do
    class? = fn calls -> last(calls, ["setProxyTargetClass"]) in [{:int, 1}, {:text, "true"}] end
    if Enum.any?(creators, class?), do: :class, else: :jdk
  end

  ## An advisor

  defp advisor(ctx, {place, {:built, class, calls}, conditional?}) do
    pointcut = pointcut_of(ctx, class, calls)

    advice =
      case advice_of(ctx, class, calls) do
        nil -> :unknown
        argument -> BuiltObjects.object(ctx, argument)
      end

    order =
      case last(calls, ["setOrder"]) do
        {:int, n} -> n
        {:text, text} -> XmlAop.integer(text)
        _ -> nil
      end

    common = %{
      expression: print(pointcut),
      pointcut: pointcut,
      returning: nil,
      arg_names: nil,
      order: order,
      conditional: conditional?
    }

    case advice_methods(ctx.java, advice) do
      [] ->
        {[], problem(place, "has an advice that is not known#{called(advice)}; it is not linked")}

      methods ->
        {Enum.map(methods, &Map.merge(common, &1)), computed(place, pointcut)}
    end
  end

  defp advisor(_ctx, {place, _object, _conditional?}),
    do: {[], problem(place, "is an advisor that the code computes; its advice is not linked")}

  defp called({:built, class, _calls}), do: " (#{class})"
  defp called(_advice), do: ""

  defp problem({place, name}, why), do: [{place, :aspect_not_supported, said(name, why)}]

  defp computed({place, name}, pointcut) do
    if computed?(pointcut),
      do: [
        {place, :unresolved_pointcut,
         said(name, "has a pointcut that the code computes; its advice is possible at every bean")}
      ],
      else: []
  end

  defp said(nil, why), do: why
  defp said(name, why), do: "#{name} #{why}"

  defp computed?({op, a, b}) when op in [:and, :or], do: computed?(a) or computed?(b)
  defp computed?(pointcut), do: pointcut == {:code, nil}

  # The advice is the last argument of a constructor, unless it is set.
  defp advice_of(ctx, class, calls) do
    given =
      for {"<init>", arguments} <- calls,
          argument = List.last(arguments),
          object?(argument),
          do: argument

    case last(calls, ["setAdvice", "setAdviceBeanName"]) do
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

  defp last(calls, names) do
    Enum.reduce(calls, nil, fn {name, arguments}, found ->
      if name in names, do: List.first(arguments, :unknown), else: found
    end)
  end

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
      expression = last(calls, ["setExpression"]) -> expression(expression)
      class?(ctx, class, "NameMatchMethodPointcutAdvisor") -> by_name(ctx, calls)
      class?(ctx, class, "RegexpMethodPointcutAdvisor") -> regexp(calls)
      own = matches(ctx, class) -> own
      true -> held(ctx, class, calls)
    end
  end

  defp held(ctx, class, calls) do
    given = for {"<init>", [pointcut, _advice]} <- calls, do: pointcut

    held =
      last(calls, ["setPointcut"]) || List.last(given) || overridden(ctx, class, "getPointcut")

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
        calls |> last(["setExpression"]) |> expression()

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
      calls |> texts(~w(setMappedName setMappedNames addMethodName)) |> texts_as(&{:names, &1})

    case last(calls, ["setClassFilter"]) do
      nil -> names
      filter -> {:and, names, given(ctx, filter)}
    end
  end

  defp regexp(calls) do
    given = for {"<init>", [patterns, _advice]} <- calls, do: {"setPatterns", [patterns]}
    excluded = texts(calls, ~w(setExcludedPattern setExcludedPatterns))

    case texts_as(texts(given ++ calls, ~w(setPattern setPatterns)), & &1) do
      {:code, _} = unknown -> unknown
      _ when excluded == nil -> {:code, nil}
      patterns -> {:regexp, patterns, excluded}
    end
  end

  # All texts that the calls are given: each setter replaces those before,
  # `add…` adds one; nil if the code computes one of them.
  defp texts(calls, names) do
    for {name, [argument | _]} <- calls, name in names, reduce: [] do
      before ->
        given = given_texts(name, argument)
        if String.starts_with?(name, "add"), do: before && given && before ++ given, else: given
    end
  end

  defp given_texts(_name, {:texts, texts}), do: texts

  # XML writes several with commas between them.
  defp given_texts(name, {:text, text}),
    do: if(String.ends_with?(name, "s"), do: split(text), else: [text])

  defp given_texts(_name, _argument), do: nil

  defp split(text), do: text |> String.split(",", trim: true) |> Enum.map(&String.trim/1)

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
  def prepare({:names, names}) do
    {patterns, exact} = Enum.split_with(names, &String.contains?(&1, "*"))
    {:names, {MapSet.new(exact), Enum.map(patterns, &TypePattern.glob/1)}}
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

  def select({:names, {exact, patterns}}, target, _java, _expressions) do
    for {_, declared, _} = m <- target.methods,
        name = Java.method_name(declared),
        name in exact or Enum.any?(patterns, &TypePattern.glob?(&1, name)),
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

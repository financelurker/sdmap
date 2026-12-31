# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapSpring.AnnotationCode do
  @moduledoc """
  The application's own methods that Spring calls for an annotation, such
  as `mayRead` for `@PreAuthorize("@guard.mayRead(#id)")` or the
  `KeyGenerator` that `@Cacheable` names: they run with each call of the
  annotated method, though no code there calls them.

  `SdmapSpring.Aspects` says what each annotation calls (`t:request/0`);
  this module finds the methods:

    * of an expression (SpEL), the methods it calls on a bean
      (`@guard.mayRead(#id)`), a class (`T(com.shop.Keys).of(#id)`), the
      annotated method's object (`#root.target.key()`), its parameters
      (`#order.key()`, `#p0.key()`), its result (`#result.key()`), and on
      what these give (`#order.customer.key()`);
    * of a bean with a name, or of all beans of an interface, the method
      that Spring calls, also where a `@Bean` method makes the bean as a
      lambda;
    * what a `CachingConfigurer` sets for the whole application.

  A method is found by its name and number of arguments, in the class or
  the nearest super type that has one. Where the object may be of several
  classes, or several methods fit, each is possible; for a type with more
  than eight below it, only the method that it declares. Code that is not in
  the map, such as that of the JDK or of a library, is left out. A bean, a
  method or a variable that is not found is named, never guessed.
  """

  alias SdmapJavaFlow.{Constraints, Types}
  alias SdmapSdk.{Aspect, Diagnostic, Element, Link}
  alias SdmapSpel.Tree
  alias SdmapSpring.{Executors, Java, Proxied, Recovery, ValidatedObjects, WebCallbacks}

  @permission_evaluator "org.springframework.security.access.PermissionEvaluator"
  @configurers ~w(org.springframework.cache.annotation.CachingConfigurer
                  org.springframework.cache.annotation.CachingConfigurerSupport
                  org.springframework.scheduling.annotation.AsyncConfigurer
                  org.springframework.scheduling.annotation.AsyncConfigurerSupport)
  @retry_listener "org.springframework.retry.RetryListener"
  @task_executor "org.springframework.core.task.TaskExecutor"
  @spring_executor ~r/\Aorg\.springframework\..*Task(Executor|Scheduler)\z/
  @task_decorator "org.springframework.core.task.TaskDecorator"

  # Interfaces whose beans Spring looks for, each with the types that show
  # that a class implements it.
  @looked_for %{
    @permission_evaluator => [@permission_evaluator],
    @retry_listener => [
      @retry_listener,
      "org.springframework.retry.listener.RetryListenerSupport",
      "org.springframework.retry.listener.MethodInvocationRetryListenerSupport"
    ],
    @task_executor => [@task_executor, "org.springframework.core.task.AsyncTaskExecutor"],
    @task_decorator => [@task_decorator]
  }

  # The classes below a type whose methods are named one by one: more would
  # give links for each pair of an annotation and a class.
  @most 8

  @typedoc """
  What an annotation calls:

    * `{:expression, text, root}`: the methods that an expression calls;
      `root` tells what the names in it mean;
    * `{:bean, name, method, arity}`: a method of the bean;
    * `{:class, name, method, arity}`: a method of an object of the class;
    * `{:configured, getter, method, arity}`: a method of what the getter
      of a `CachingConfigurer` or `AsyncConfigurer` returns, if there is
      one;
    * `{:every, interface, method, arity}`: a method of each bean of an
      interface;
    * `{:listener, name, method, arity}`: the same as of a bean, where the
      bean may leave the method out;
    * `{:executor, name}`: what runs around a task in the executor bean, or
      in the one that Spring takes without a name (nil);
    * `{:method, key}`: the method with the key;
    * `{:object, type, groups}`: the validation of an object
      (`SdmapSpring.ValidatedObjects`);
    * `{:recover, name, key}`: the `@Recover` methods for the method with
      the key (`SdmapSpring.Recovery`), with a name or nil.

  An expression with the root `:retry` may also be a template: the text
  between `\#{` and `}` is the expression.
  """
  @type what ::
          {:expression, String.t(), :security | :caching | :event | :retry}
          | {:bean | :class | :configured | :every | :listener, String.t(), String.t(), arity()}
          | {:executor, String.t() | nil}
          | {:method, String.t()}
          | Constraints.object()
          | {:recover, String.t() | nil, String.t()}

  @typedoc """
  A call: `what`, when it runs, its `order` among what runs at the same
  place (nil for the last), whether it only may run, and, if it never lets
  the annotated method run, `proceeds: "never"`.
  """
  @type request :: %{
          required(:what) => what(),
          required(:phase) => String.t(),
          required(:order) => integer() | nil,
          required(:possible) => boolean(),
          optional(:proceeds) => String.t()
        }

  @typedoc "The beans and types that calls are looked up in."
  @opaque context :: %{
            java: Java.t(),
            beans: %{String.t() => [{Proxied.bean(), boolean()}]},
            library: %{String.t() => String.t()},
            types: Types.t(),
            thrown: Recovery.thrown(),
            configured: %{String.t() => [String.t()]},
            decorators: %{String.t() => [{String.t(), boolean()}]},
            beans_of: %{String.t() => [{String.t(), boolean()}]},
            only_executor: [{Element.t(), boolean()} | String.t()],
            wraps: %{String.t() => Executors.wrap()},
            runs_task: %{String.t() => [non_neg_integer()]}
          }

  @doc "The context for the beans of an artifact; `read` gives the bytes of a class."
  @spec context(Java.t(), Proxied.t(), (Element.t() -> {:ok, binary()} | term())) :: context()
  def context(java, %{beans: beans, library: library, conditional: conditional}, read) do
    flow = java |> SdmapJavaFlow.context(%{}) |> SdmapJavaFlow.with_lambdas()
    configurers = for b <- beans, implements?(java, b.class, @configurers), do: b.class
    getters = Enum.flat_map(configurers, &Java.methods(java, &1))

    decorators =
      flow
      |> Executors.decorators(library |> Enum.map(& &1.class) |> Enum.uniq_by(& &1.key))
      |> Map.merge(
        for m <- getters,
            Java.method_name(m) == "getAsyncExecutor",
            into: %{},
            do: {"getAsyncExecutor()", Executors.decorators_in(flow, m)}
      )

    context = %{
      java: java,
      beans:
        for(bean <- beans, {name, sure?} <- bean.names, do: {name, {bean, sure?}})
        |> Enum.group_by(&elem(&1, 0), &elem(&1, 1)),
      library: Map.new(library, &{&1.name, &1.type}),
      types: Java.described_types(java),
      thrown: Recovery.thrown(java, read),
      configured: configured(flow, getters),
      decorators: decorators,
      beans_of:
        @looked_for
        |> Map.merge(WebCallbacks.interfaces())
        |> Map.new(fn {interface, types} ->
          {interface,
           implementing(java, beans, conditional, types) ++ lambdas(java, library, types)}
        end)
    }

    # The same for each `@Async` method that names no executor.
    context = Map.put(context, :only_executor, only_executor(context))
    {wraps, runs} = Executors.wrapping(java, context.types, task_decorators(context))
    Map.merge(context, %{wraps: wraps, runs_task: runs})
  end

  defp task_decorators(ctx) do
    named = for {_executor, all} <- ctx.decorators, {name, _sure?} <- all, do: name

    for what <- [
          {:every, @task_decorator, "decorate", 1} | Enum.map(named, &{:class, &1, "decorate", 1})
        ],
        {m, _sure?} <- find(ctx, nil, what),
        uniq: true,
        do: m
  end

  @doc "The nodes where the code around a task runs it, by the id of the method."
  @spec runs_task(context()) :: %{String.t() => [non_neg_integer()]}
  def runs_task(context), do: context.runs_task

  defp implementing(java, beans, conditional, types) do
    for %{kind: :class} = b <- beans,
        implements?(java, b.class, types),
        do: {b.class.key, Proxied.sure?(b) and b.class.key not in conditional}
  end

  # A `@Bean` method may give a lambda for an interface that the map does not hold.
  defp lambdas(java, library, types) do
    for %{declared: declared, type: type} = bean <- library,
        declared in types and is_map(Java.method(java, type)),
        do: {type, bean.sure?}
  end

  @doc "The classes and lambdas of the beans of an interface, each with whether it is sure."
  @spec every(context(), String.t()) :: [{String.t(), boolean()}]
  def every(context, interface), do: context.beans_of[interface]

  @doc """
  The links from what runs around each task that the code hands to an executor bean
  (`SdmapSpring.Executors.tasks/2`), as for an `@Async` method.
  """
  @spec around_tasks(context(), [Element.t()]) :: [Link.t()]
  def around_tasks(%{decorators: decorators}, _classes) when decorators == %{}, do: []

  def around_tasks(%{java: java} = context, classes) do
    flow = SdmapJavaFlow.context(java, java.callers)

    for {task, beans, sure?} <- Executors.tasks(flow, classes),
        requests =
          for(
            name <- beans,
            is_map_key(context.decorators, name),
            do: %{what: {:executor, name}, phase: "before", order: nil, possible: not sure?}
          ),
        requests != [],
        {links, _missing} =
          links(context, task, requests,
            mechanism: "pipeline",
            stage: "invocation",
            binding: "registration"
          ),
        link <- links,
        do: link
  end

  # The classes, or lambdas, of what the getters of the application's
  # configurers return, by the getter.
  defp configured(flow, getters) do
    for m <- getters,
        "bridge" not in access(m),
        {name, _sure?} <- SdmapJavaFlow.returned(flow, m, false),
        uniq: true do
      {Java.method_name(m), name}
    end
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
  end

  defp implements?(java, class, types) do
    Enum.any?(Java.hierarchy(java, class), fn %{attributes: a} ->
      Enum.any?([a["super"] | a["interfaces"] || []], &(&1 in types))
    end)
  end

  @doc """
  The links from the methods that the `requests` call to the annotated
  `element`, a method or a class, with the options `opts` of
  `SdmapSdk.Aspect.intercepts/3`: one for each method (`around` if it runs
  before and after), and a warning (`rule_bean_not_found`) for each call
  that was not found.
  """
  @spec links(context(), Element.t(), [request()], [Aspect.option()]) ::
          {[Link.t()], [Diagnostic.t()]}
  def links(context, element, requests, opts) do
    found =
      for request <- requests,
          found <- find(context, element, request.what),
          {request, found} <- wrapped(context, request, found) do
        with {%Element{} = method, sure?} <- found do
          %{
            method: method,
            phase: request.phase,
            order: request.order,
            proceeds: request[:proceeds],
            possible: request.possible or not sure?
          }
        end
      end

    {missing, calls} = Enum.split_with(found, &is_binary/1)

    links =
      for {id, same} <- calls |> Enum.group_by(& &1.method.id) |> Enum.sort(), id != element.id do
        call = merged(same)

        Aspect.intercepts(
          id,
          element.id,
          Keyword.merge(opts,
            phase: call.phase,
            order: call.order,
            proceeds: call.proceeds || opts[:proceeds],
            heuristic: opts[:heuristic] || call.possible
          )
        )
      end

    {links,
     for(text <- missing |> Enum.uniq() |> Enum.sort(), do: not_found(context, element, text))}
  end

  # A decorator gives back other code in the place of a task: that runs around it.
  defp wrapped(%{wraps: wraps}, request, {%{id: id}, sure?} = found) when is_map_key(wraps, id) do
    wrap = wraps[id]
    around = Map.merge(request, %{phase: "around", proceeds: wrap.proceeds})
    code = {around, {wrap.method, sure? and wrap.sure?}}
    if wrap.beside?, do: [{request, found}, code], else: [code]
  end

  defp wrapped(_context, request, found), do: [{request, found}]

  defp not_found(%{java: java}, element, call) do
    Diagnostic.warning(
      :rule_bean_not_found,
      "#{element.key}: an annotation calls #{call}, but no such method is in the map",
      %{"source" => java.artifact.source, "item" => "artifact", "element" => element.id}
    )
  end

  # Without an order, `nil` sorts behind every number.
  defp merged(same) do
    first = Enum.min_by(same, & &1.order)
    phases = same |> Enum.map(& &1.phase) |> Enum.uniq()
    proceeds = if Enum.all?(same, & &1.proceeds), do: first.proceeds

    %{
      first
      | phase: if(match?([_], phases), do: first.phase, else: "around"),
        proceeds: proceeds,
        possible: Enum.all?(same, & &1.possible)
    }
  end

  ## Finding methods: each as `{method, sure?}`, or the text of a call that
  ## is not found

  defp find(ctx, element, {:expression, text, root}) do
    for node <- parsed(text, root),
        call <- Tree.calls(node),
        found <- called(ctx, element, root, call),
        uniq: true,
        do: found
  end

  defp find(ctx, _element, {:bean, name, method, arity}),
    do: of_bean(ctx, name, method, arity)

  defp find(ctx, _element, {:class, name, method, arity}),
    do: of_object(ctx, name, method, arity, true)

  defp find(ctx, _element, {:configured, getter, method, arity}) do
    names = Map.get(ctx.configured, getter, [])

    for name <- names,
        {m, sure?} <- of_object(ctx, name, method, arity, true),
        do: {m, sure? and match?([_], names)}
  end

  # A listener need not have each of the methods.
  defp find(ctx, _element, {:listener, name, method, arity}) do
    found = of_bean(ctx, name, method, arity)
    if is_map_key(ctx.beans, name), do: Enum.reject(found, &is_binary/1), else: found
  end

  defp find(ctx, _element, {:every, interface, method, arity}) do
    for {key, bean?} <- ctx.beans_of[interface],
        {m, sure?} <- of_object(ctx, key, method, arity, true),
        do: {m, sure? and bean?}
  end

  defp find(ctx, _element, {:method, key}), do: [{Java.method(ctx.java, key), true}]

  defp find(ctx, _element, {:object, _, _} = object),
    do: [{ValidatedObjects.element(ctx.java.artifact, object), true}]

  defp find(ctx, _element, {:recover, name, key}) do
    method = Java.method(ctx.java, key)
    ctx.java |> Recovery.of(ctx.types, ctx.thrown, method, name) |> several()
  end

  defp find(ctx, element, {:executor, nil}) do
    cond do
      is_map_key(ctx.decorators, "getAsyncExecutor()") ->
        find(ctx, element, {:configured, "getAsyncExecutor", "execute", 1}) ++
          decorating(ctx, "getAsyncExecutor()")

      is_map_key(ctx.beans, "taskExecutor") or is_map_key(ctx.library, "taskExecutor") ->
        find(ctx, element, {:executor, "taskExecutor"})

      true ->
        ctx.only_executor
    end
  end

  # An executor that no code of the application makes, such as Spring
  # Boot's, is no mistake.
  defp find(ctx, _element, {:executor, name}) do
    own =
      for bean <- ctx.beans[name] || [],
          method <- ["execute", "submit"],
          found <- on_bean(ctx, bean, method, 1),
          do: found

    own ++ decorating(ctx, name)
  end

  # The only bean that is a `TaskExecutor` of Spring; without one, Spring
  # Boot's own, which takes the decorator among the beans.
  defp only_executor(ctx) do
    made = for {name, type} <- Enum.sort(ctx.library), type =~ @spring_executor, do: name

    case {ctx.beans_of[@task_executor], made} do
      {[], []} ->
        find(ctx, nil, {:every, @task_decorator, "decorate", 1})

      {own, made} ->
        one? = match?([_], own ++ made)

        found =
          find(ctx, nil, {:every, @task_executor, "execute", 1}) ++
            Enum.flat_map(made, &decorating(ctx, &1))

        for {m, sure?} <- found, do: {m, sure? and one?}
    end
  end

  defp decorating(ctx, executor) do
    for {decorator, sure?} <- ctx.decorators[executor] || [],
        what =
          if(decorator == @task_decorator,
            do: {:every, @task_decorator, "decorate", 1},
            else: {:class, decorator, "decorate", 1}
          ),
        {m, only?} <- find(ctx, nil, what),
        do: {m, sure? and only?}
  end

  defp parsed(text, :retry) do
    if text =~ "\#{" do
      {:ok, template} = SdmapSpel.parse_template(text)
      for %{kind: :expression, node: node} <- template.parts, do: node
    else
      parsed(text, nil)
    end
  end

  defp parsed(text, _root) do
    case SdmapSpel.parse(text) do
      {:ok, node} -> [node]
      _ -> []
    end
  end

  # `hasPermission(…)` in a rule asks the application's own evaluator.
  defp called(ctx, _element, :security, {[], "hasPermission", arity}) do
    # Of several evaluators, the rules ask one.
    one? = match?([_], ctx.beans_of[@permission_evaluator])
    every = {:every, @permission_evaluator, "hasPermission", arity + 1}
    for {m, sure?} <- find(ctx, nil, every), do: {m, sure? and one?}
  end

  defp called(ctx, _element, _root, {[{:bean, name}], method, arity}),
    do: of_bean(ctx, name, method, arity)

  defp called(ctx, element, root, {on, method, arity}) do
    case type_of(ctx, element, root, on) do
      {:unknown, text} -> ["#{text}.#{method}"]
      {name, exact?} -> of_object(ctx, name, method, arity, exact?)
      nil -> []
    end
  end

  # The type of what the steps give, and whether an object is of just this
  # class; nil if the map does not tell and it is not the application's.
  defp type_of(ctx, element, root, [{:variable, v} | [_ | _] = steps]) when v in ~w(root this),
    do: of_root(ctx, element, root, steps)

  defp type_of(ctx, %{type: "function"} = m, :caching, [{:variable, "result"} | steps]),
    do: follow(ctx, {m.attributes["returns"], false}, steps)

  # The event is what the listener takes.
  defp type_of(ctx, element, :event, [{:variable, "event"} | steps]),
    do: follow(ctx, {List.first(element.attributes["parameters"] || []), false}, steps)

  defp type_of(ctx, element, _root, [{:variable, name} | steps]) do
    case parameter(element, name) do
      nil -> {:unknown, "##{name}"}
      type -> follow(ctx, {type, false}, steps)
    end
  end

  defp type_of(ctx, _element, _root, [{kind, name} | steps]) when kind in [:type, :new],
    do: follow(ctx, {name, true}, steps)

  defp type_of(ctx, _element, _root, [{:bean, name} | steps]) do
    case ctx.beans[name] do
      [{%{class: class}, _sure?}] -> follow(ctx, {class.key, true}, steps)
      _ -> nil
    end
  end

  defp type_of(ctx, element, root, steps), do: of_root(ctx, element, root, steps)

  # What the names that Spring gives an expression stand for.
  defp of_root(ctx, element, root, [{:property, name} | steps]) do
    case {root, name} do
      {:caching, "target"} -> follow(ctx, {class_key(element), false}, steps)
      {:security, "this"} -> follow(ctx, {class_key(element), false}, steps)
      {:security, "returnObject"} -> follow(ctx, {element.attributes["returns"], false}, steps)
      {:event, "event"} -> type_of(ctx, element, :event, [{:variable, name} | steps])
      _ -> nil
    end
  end

  defp of_root(_ctx, _element, _root, _steps), do: nil

  defp class_key(%{key: key}), do: key |> String.split("#", parts: 2) |> hd()

  # The declared type of a parameter by its name, that of `@P` or `@Param`,
  # or its place (`p0`, `a0`).
  defp parameter(%{type: "function", attributes: a}, name) do
    types = a["parameters"] || []
    named = a["parameter_annotations"] || []

    given =
      Enum.find_index(named, fn annotations ->
        Enum.any?(annotations, fn annotation ->
          annotation["type"] =~ ~r/\.(P|Param)\z/ and Java.string(annotation, "value") == name
        end)
      end)

    index =
      given || Enum.find_index(a["parameter_names"] || [], &(&1 == name)) ||
        with([_, n] <- Regex.run(~r/\A[pa](\d{1,3})\z/, name), do: String.to_integer(n))

    if index, do: Enum.at(types, index)
  end

  defp parameter(_class, _name), do: nil

  # The type at the end of a chain of properties and calls.
  defp follow(_ctx, {nil, _exact?}, _steps), do: nil
  defp follow(_ctx, type, []), do: type

  defp follow(ctx, {name, _exact?}, [step | steps]) do
    with %Element{} = class <- ctx.java.types[name],
         type when is_binary(type) <- given(ctx.java, class, step) do
      follow(ctx, {type, false}, steps)
    else
      _ -> nil
    end
  end

  defp given(java, class, {:method, name, arity}) do
    java |> fitting(class, name, arity) |> Enum.find_value(& &1.attributes["returns"])
  end

  defp given(java, class, {:property, name}) do
    upper = String.replace_prefix(name, String.first(name), String.upcase(String.first(name)))

    Enum.find_value(["get" <> upper, "is" <> upper, name], &given(java, class, {:method, &1, 0})) ||
      get_in(Java.fields(java, class), [name, "type"])
  end

  defp given(_java, _class, _step), do: nil

  defp of_bean(ctx, name, method, arity) do
    case {ctx.beans[name], ctx.library[name]} do
      {nil, nil} ->
        ["@#{name}.#{method}"]

      {nil, type} ->
        of_object(ctx, type, method, arity, true)

      {beans, _library} ->
        found = Enum.flat_map(beans, &on_bean(ctx, &1, method, arity))
        if found == [], do: ["@#{name}.#{method}"], else: found
    end
  end

  defp on_bean(ctx, {%{kind: :class, class: class}, sure?}, method, arity) do
    for {m, only?} <- several(fitting(ctx.java, class, method, arity)), do: {m, only? and sure?}
  end

  # Known by its interface: the code is that of a lambda or a fragment.
  defp on_bean(_ctx, {%{methods: methods}, sure?}, method, arity) do
    found = for {code, declared} <- methods, fits?(declared, method, arity), do: code
    for {m, only?} <- several(found), do: {m, only? and sure?}
  end

  # The methods that run on an object of a class of the map, or of one
  # below it if it need not be of just this class; the code of a lambda.
  defp of_object(ctx, name, method, arity, exact?) do
    case {ctx.java.types[name], Java.method(ctx.java, name)} do
      {nil, nil} -> []
      {nil, lambda} -> [{lambda, true}]
      {class, _} -> of_class(ctx, class, method, arity, exact?)
    end
  end

  defp of_class(ctx, class, method, arity, exact?) do
    below = if exact?, do: [], else: Types.get(ctx.types, class.key).subtypes
    declared = fitting(ctx.java, class, method, arity)

    # The declared method stands for those of more classes than that.
    found =
      if declared == [] or length(below) > @most,
        do: [],
        else: implementations(ctx, [class.key | below], method, arity)

    if found == [], do: for(m <- declared, do: {m, false}), else: several(found)
  end

  defp implementations(ctx, names, method, arity) do
    for name <- names,
        type = ctx.java.types[name],
        "abstract" not in access(type),
        m <- fitting(ctx.java, type, method, arity),
        uniq: true,
        do: m
  end

  defp several(methods), do: for(m <- methods, do: {m, match?([_], methods)})

  # The methods with this name and number of parameters in the class or the
  # nearest super type that has one with code, else those without.
  defp fitting(java, class, name, arity) do
    found =
      for type <- Java.hierarchy(java, class),
          methods = Enum.filter(Java.methods(java, type), &fits?(&1, name, arity)),
          methods != [],
          do: methods

    Enum.find(found, List.first(found) || [], fn methods ->
      Enum.any?(methods, &("abstract" not in access(&1)))
    end)
  end

  defp fits?(m, name, arity) do
    Java.method_name(m) == name and length(m.attributes["parameters"] || []) == arity and
      "bridge" not in access(m)
  end

  defp access(element), do: element.attributes["access"] || []
end

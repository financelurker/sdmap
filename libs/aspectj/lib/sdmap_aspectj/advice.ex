# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapAspectJ.Advice do
  @moduledoc """
  The advice of `@Aspect` classes, as the `jar` analyzer found them:
  `read/3` gives each advice method with its phase and its pointcut,
  `proceeds/3` tells whether its code goes on to what it intercepts, and
  `join_points/3` gives the methods that a pointcut is matched with.

  A pointcut stands in the advice annotation (`value`, or `pointcut` of
  `@AfterReturning` and `@AfterThrowing`) or is named by a `@Pointcut`
  method (`service()` in the aspect or a class above it,
  `com.shop.Pointcuts.service()` elsewhere). An aspect also has the advice
  of its super classes, and an abstract pointcut is the one that the aspect
  gives. Parameters that a pointcut binds (`@annotation(audited)`,
  `args(id, ..)`) take the types of the advice's or pointcut method's
  parameters, by their names in the class file or in `argNames`.

  Which methods an aspect reaches, and whether it is on, is up to what
  applies it, such as Spring's proxies. How annotations are found is, too
  (`t:finder/0`): Spring also takes meta-annotations.
  """

  alias SdmapAspectJ.{Pointcut, TypePattern}
  alias SdmapJavaArchive.{ClassFile, Descriptor}
  alias SdmapJavaFlow.{Classes, Reaching, Types}
  alias SdmapSdk.Element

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
  # What `around` advice gets, and the methods of it that go on: of an
  # `@Aspect` class, of an `aspect` by AspectJ's compiler, and of an
  # interceptor of the AOP Alliance.
  @proceeding %{
    "org.aspectj.lang.ProceedingJoinPoint" => ["org.aspectj.lang.ProceedingJoinPoint#proceed("],
    "org.aspectj.runtime.internal.AroundClosure" => [
      "org.aspectj.runtime.internal.AroundClosure#run("
    ],
    "org.aopalliance.intercept.MethodInvocation" => [
      "org.aopalliance.intercept.MethodInvocation#proceed(",
      "org.aopalliance.intercept.Joinpoint#proceed("
    ]
  }
  @proceed @proceeding |> Map.values() |> Enum.concat()

  @typedoc """
  An advice method of an aspect: when it runs (`phase`), its pointcut as
  written (`expression`) and ready to match, the parameter that gets what
  the method returns (`returning`), where its pointcut looks up names
  (`scope`), and whether it goes on (`proceeds`, see `proceeds/3`).
  """
  @type t :: %{
          :aspect => Element.t(),
          :method => Element.t(),
          :phase => String.t(),
          :expression => String.t() | nil,
          :pointcut => Pointcut.prepared(),
          :returning => String.t() | nil,
          :scope => Pointcut.scope(),
          :proceeds => String.t() | nil,
          optional(atom()) => term()
        }

  @typedoc "Advice whose pointcut does not parse: as `t:t/0`, without `pointcut` and `proceeds`."
  @type unread :: %{atom() => term()}

  @typedoc "The annotations of a type among those of an element."
  @type finder :: ([map()], String.t() -> [map()])

  @typedoc "The exceptions that the methods of a class declare, by signature."
  @type throws :: (Element.t() -> %{String.t() => [String.t()]})

  @doc "Whether a class is an aspect: it or a super class has `@Aspect`."
  @spec aspect?(Classes.t(), Element.t(), finder()) :: boolean()
  def aspect?(java, class, find) do
    java
    |> Classes.hierarchy(class)
    |> Enum.any?(&(find.(Classes.annotations(&1), @aspect) != []))
  end

  @doc """
  The advice methods of the `aspects`, their own and those of their super
  classes, with their pointcuts; and those whose pointcut does not parse,
  with the reason.
  """
  @spec read(Classes.t(), [Element.t()], finder()) :: {[t()], [{unread(), String.t()}]}
  def read(java, aspects, find) do
    {advices, failed} =
      aspects
      |> Enum.flat_map(&advices(java, &1, find))
      |> Enum.map(&prepare(java, &1, find))
      |> Enum.split_with(&match?({:ok, _}, &1))

    {for({:ok, advice} <- advices, do: advice), for({:error, f} <- failed, do: f)}
  end

  defp advices(java, aspect, find) do
    for class <- Classes.hierarchy(java, aspect),
        m <- Classes.methods(java, class),
        {type, phase} <- Enum.sort(@advices),
        [a | _] <- [find.(Classes.annotations(m), type)],
        do: %{
          aspect: aspect,
          method: m,
          phase: phase,
          expression: expression(a),
          returning: Classes.string(a, "returning"),
          scope: scope(aspect, class, m, a)
        }
  end

  @doc """
  Advice that is declared elsewhere than in an annotation, such as in XML,
  with its pointcut: `advice` is as `t:t/0`, without `pointcut`, `scope` and
  `proceeds`, and has the `arg_names` of its method as `argNames` gives
  them, or nil. Without a `method`, its pointcut binds nothing. Names in the
  pointcut are looked up from nowhere, so they must be complete.
  """
  @spec declared(Classes.t(), map(), finder()) :: {:ok, t()} | {:error, {unread(), String.t()}}
  def declared(java, advice, find) do
    {names, advice} = Map.pop(advice, :arg_names)
    bindings = if advice.method, do: bindings(advice.method, names), else: %{}
    prepare(java, Map.put(advice, :scope, %{bindings: bindings, package: "", scope: ""}), find)
  end

  @doc """
  The advice with `proceeds`: what its code says about going on to the
  method it intercepts, or `nil` if it always does; and the nodes of the
  control flow where it goes on, by the id of the method.
  """
  @spec proceeds(Classes.t(), Types.t(), [t()]) ::
          {[t()], %{SdmapSpec.Id.t() => [non_neg_integer()]}}
  def proceeds(java, types, advices) do
    asked =
      for %{phase: "around", method: m} <- advices,
          index = Enum.find_index(parameter_types(m), &is_map_key(@proceeding, &1)),
          index != nil,
          uniq: true,
          do: {m, index}

    proceed? = &String.starts_with?(&1, @proceed)
    {outcomes, places} = Reaching.parameters(java, types, asked, proceed?)
    around = Map.new(outcomes, fn {{id, _}, outcome} -> {id, outcome} end)
    {for(a <- advices, do: %{a | proceeds: proceeds(a, around)}), places}
  end

  defp proceeds(%{phase: "around", method: m}, around) do
    case Map.get(around, m.id, :never) do
      :always -> nil
      outcome -> Atom.to_string(outcome)
    end
  end

  defp proceeds(%{phase: "before", method: m}, _around),
    do: if(Reaching.returns?(m), do: nil, else: "never")

  defp proceeds(_advice, _around), do: nil

  # Where a pointcut stands: named ones are looked up from the aspect.
  defp scope(aspect, class, method, annotation) do
    names = Classes.string(annotation, "argNames")
    %{bindings: bindings(method, names), package: package(class.key), scope: aspect.key}
  end

  defp prepare(java, advice, find) do
    case Pointcut.parse(advice.expression || "") do
      {:ok, pointcut} ->
        prepared = Pointcut.prepare(pointcut, advice.scope, &named(java, find, &1, &2, &3))
        {:ok, Map.merge(advice, %{pointcut: prepared, proceeds: nil})}

      {:error, reason} ->
        {:error, {advice, reason}}
    end
  end

  defp expression(a) do
    pointcut = Classes.string(a, "pointcut")
    value = Classes.string(a, "value")
    if pointcut in [nil, ""], do: value, else: pointcut
  end

  # Parameter names by `arg_names`, or from the class file, as types; `nil`
  # if they are not known.
  defp bindings(method, arg_names) do
    types = parameter_types(method)

    names =
      case arg_names do
        text when is_binary(text) and text != "" ->
          text |> String.split(",") |> Enum.map(&String.trim/1)

        _ ->
          method.attributes["parameter_names"]
      end

    cond do
      types == [] ->
        %{}

      is_list(names) and length(names) == length(types) ->
        for {name, type} <- Enum.zip(names, types),
            type not in @join_points,
            into: %{},
            do: {name, type}

      true ->
        nil
    end
  end

  defp parameter_types(method) do
    case Descriptor.method(method.attributes["descriptor"] || "") do
      {:ok, {params, _returns}} -> params
      :error -> method.attributes["parameters"] || []
    end
  end

  # The `@Pointcut` method that an expression in the class `scope` names:
  # `service()` in the class or above it, `Pointcuts.service()` elsewhere.
  defp named(java, find, scope, name, arity) do
    {classes, method} =
      case Regex.run(~r/\A(.*)\.([^.]+)\z/s, name) do
        nil -> {[scope], name}
        [_, type, method] -> {type_names(type, scope), method}
      end

    Enum.find_value(classes, :error, fn class ->
      with %Element{} = found <- java.types[class], do: named_in(java, find, found, method, arity)
    end)
  end

  defp named_in(java, find, class, method, arity) do
    methods =
      for c <- Classes.hierarchy(java, class),
          m <- Classes.methods(java, c),
          named?(Classes.method_name(m), method),
          length(parameter_types(m)) == arity,
          do: {c, m}

    Enum.find_value(methods, fn {c, m} ->
      with [a | _] <- find.(Classes.annotations(m), @pointcut),
           {:ok, pointcut} <- Pointcut.parse(Classes.string(a, "value") || "") do
        {:ok, pointcut, scope(class, c, m, a)}
      else
        _ -> nil
      end
    end)
  end

  # AspectJ's compiler names the pointcut `service()` of an `aspect`
  # `ajc$pointcut$$service$2f3`.
  defp named?("ajc$pointcut$$" <> name, method), do: String.starts_with?(name, method <> "$")
  defp named?(name, method), do: name == method

  # What a type name may stand for: a class, a nested class (`Outer.Inner`),
  # one of the same package or one nested in the same class.
  defp type_names(type, scope) do
    for name <- [type, package(scope) <> "." <> type, scope <> "$" <> type],
        nested <- nested_names(name),
        do: nested
  end

  defp nested_names(name) do
    case Regex.run(~r/\A(.*)\.([^.]+)\z/s, name) do
      [_, outer, inner] -> [name | Enum.map(nested_names(outer), &(&1 <> "$" <> inner))]
      nil -> [name]
    end
  end

  @doc """
  The exceptions that the methods of a class declare, by signature, as a
  function of the class; `read` gives a class's bytes. It reads nothing
  unless a pointcut of the `advices` asks for them.
  """
  @spec throws([t()], (Element.t() -> {:ok, binary()} | term())) :: throws()
  def throws(advices, read) do
    if Enum.any?(advices, &Pointcut.uses?(&1.pointcut, :throws)),
      do: &declared(read, &1),
      else: fn _ -> %{} end
  end

  defp declared(read, class) do
    case read.(class) do
      {:ok, bytes} -> ClassFile.throws(bytes)
      _ -> %{}
    end
  end

  @doc "The join points of methods, their execution, by their ids."
  @spec join_points(Classes.t(), [Element.t()], throws()) :: %{
          SdmapSpec.Id.t() => Pointcut.prepared_method()
        }
  def join_points(java, methods, throws) do
    for {_id, [first | _] = own} <- Enum.group_by(methods, & &1.parent),
        throws = throws.(java.types[first.key |> String.split("#", parts: 2) |> hd()]),
        m <- own,
        into: %{},
        do: {m.id, join_point(m, throws)}
  end

  defp join_point(m, throws) do
    a = m.attributes
    {parameters, returns} = signature(m)
    generic = a["generic_parameters"] || []
    generic = if length(generic) == length(parameters), do: generic, else: parameters

    Pointcut.method(%{
      name: Classes.method_name(m),
      parameters: Enum.zip_with(generic, parameters, &generic/2),
      returns: generic(a["generic_returns"] || returns, returns),
      modifiers: a["access"] || if(a["inherited"], do: ~w(abstract public), else: []),
      annotations: Classes.annotations(m),
      parameter_annotations: a["parameter_annotations"] || [],
      throws: throws[Classes.signature(m)]
    })
  end

  # The type with its type arguments; a type variable as what it stands for.
  defp generic(generic, erased), do: if(String.contains?(generic, "<"), do: generic, else: erased)

  @doc """
  Whether `@AfterReturning` advice takes what a method, or a place within
  one, returns (`returns`), by the declared types; `lookup` tells what is
  known about a type.
  """
  @spec returned(t(), Element.t() | String.t(), TypePattern.lookup()) :: :yes | :maybe | :no
  def returned(advice, %Element{} = method, lookup),
    do: returned(advice, method |> signature() |> elem(1), lookup)

  def returned(%{returning: name}, _returns, _lookup) when name in [nil, ""], do: :yes

  def returned(%{returning: name, scope: %{bindings: %{} = bindings}}, returns, lookup)
      when is_map_key(bindings, name),
      do: Pointcut.returned(bindings[name], returns, lookup)

  def returned(_advice, _returns, _lookup), do: :maybe

  # A method's parameter and return types, from its descriptor.
  defp signature(m) do
    case Descriptor.method(m.attributes["descriptor"] || "") do
      {:ok, {params, returns}} -> {params, returns}
      :error -> {m.attributes["parameters"] || [], m.attributes["returns"] || "void"}
    end
  end

  defp package(class_key), do: class_key |> String.split(".") |> Enum.drop(-1) |> Enum.join(".")
end

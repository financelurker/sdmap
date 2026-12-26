# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapAspectJ.LoadTime do
  @moduledoc """
  Aspects that AspectJ weaves into classes while they load, as the files
  `META-INF/aop.xml` name them.

  `read/1` reads the files of one application, which count together:

    * `aspects`: each `aspect` (with its `scope`) and `concrete-aspect`
      (with its `extends` and `pointcut`s), and which aspects apply
      (`include`, `exclude`)
    * `weaver`: which classes are woven (`include`, `exclude`)

  `select/3` gives the methods that each advice runs round: of all
  classes, not only of beans, also private, static and inherited methods,
  and constructors; and the places within methods (`SdmapAspectJ.Steps`),
  if its caller knows them. Whether the classes are woven at all is up to how the
  application is started (`-javaagent`), which the caller has to say.

  The files are untrusted and only parsed (`SdmapXml`).
  """

  alias SdmapAspectJ.{Advice, Pointcut, Steps, TypePattern}
  alias SdmapJavaFlow.{Classes, Reaching, Types}
  alias SdmapSdk.Element

  @annotations "org.aspectj.lang.annotation."
  @names ~w(META-INF/aop.xml META-INF/aop-ajc.xml org/aspectj/aop.xml)

  @typedoc "Type patterns, one of which a class has to match, and those that it must not."
  @type filter :: %{
          include: [TypePattern.prepared() | :unknown],
          exclude: [TypePattern.prepared() | :unknown]
        }

  @typedoc "An aspect of the files; one that they define `extends` an abstract one."
  @type aspect :: %{
          name: String.t(),
          scope: filter(),
          extends: String.t() | nil,
          pointcuts: [{name :: String.t(), expression :: String.t()}]
        }

  @typedoc "What the files say, and the parts of them that are not read."
  @type t :: %{aspects: [aspect()], weaver: filter(), unread: [String.t()]}

  @typedoc """
  An advice with the methods it runs round, and the places within methods
  at which it runs, each with whether that is sure if the classes are
  woven; `reasons` tell why some are only possible, or
  not there.
  """
  @type selected :: %{
          advice: Advice.t(),
          methods: [{Element.t(), sure? :: boolean()}],
          steps: [Steps.found()],
          reasons: [String.t()]
        }

  @typedoc """
  The selected methods by advice, the advice whose pointcut does not parse,
  the names of the aspects that the code does not have, and the ids of the
  aspects that it has.
  """
  @type result :: %{
          selected: [selected()],
          failed: [{Advice.unread(), String.t()}],
          unknown: [String.t()],
          aspects: [SdmapSpec.Id.t()]
        }

  @doc """
  Whether a file below the classpath root is one that AspectJ reads.

      iex> SdmapAspectJ.LoadTime.file?("META-INF/aop.xml")
      true
      iex> SdmapAspectJ.LoadTime.file?("aop.xml")
      false
  """
  @spec file?(String.t()) :: boolean()
  def file?(path), do: path in @names

  @doc "Reads the files, each with its path."
  @spec read([{String.t(), binary()}]) :: t()
  def read(files) do
    {roots, unread} =
      Enum.reduce(files, {[], []}, fn {path, content}, {roots, unread} ->
        case SdmapXml.parse(content) do
          {:ok, root} -> {[root | roots], unread}
          {:error, reason} -> {roots, ["#{path} (#{reason})" | unread]}
        end
      end)

    roots = Enum.reverse(roots)
    aspects = Enum.flat_map(roots, &SdmapXml.children(&1, "aspects"))
    applied = filter(aspects)

    named =
      for part <- aspects,
          %{name: tag, attrs: %{"name" => name}} = a <- part.children,
          tag in ["aspect", "concrete-aspect"],
          applies(applied, name, fn _ -> nil end) != :no,
          do: aspect(a, name)

    advice =
      for part <- aspects,
          a <- SdmapXml.children(part, "concrete-aspect"),
          %{name: tag} when tag in ~w(before after around after-returning after-throwing) <-
            a.children,
          uniq: true,
          do: "<#{tag}> of #{a.attrs["name"]}"

    %{
      aspects: Enum.uniq_by(named, & &1.name),
      weaver: roots |> Enum.flat_map(&SdmapXml.children(&1, "weaver")) |> filter(),
      unread: Enum.reverse(unread) ++ advice
    }
  end

  defp aspect(a, name) do
    pointcuts =
      for %{attrs: %{"name" => name, "expression" => text}} <- SdmapXml.children(a, "pointcut"),
          do: {name, operators(text)}

    scope = for text <- List.wrap(a.attrs["scope"]), do: pattern(text)

    %{
      name: name,
      scope: %{include: scope, exclude: []},
      extends: if(a.name == "concrete-aspect", do: a.attrs["extends"]),
      pointcuts: pointcuts
    }
  end

  defp filter(parts) do
    within = fn tag ->
      for part <- parts,
          %{attrs: %{"within" => text}} <- SdmapXml.children(part, tag),
          do: pattern(text)
    end

    %{include: within.("include"), exclude: within.("exclude")}
  end

  defp pattern(text) do
    case text |> operators() |> TypePattern.parse() do
      {:ok, pattern} -> TypePattern.prepare(pattern, nil)
      {:error, _} -> :unknown
    end
  end

  # In XML, `&&` may be written as AND.
  defp operators(text) do
    text
    |> String.replace(~r/\bAND\b/, "&&")
    |> String.replace(~r/\bOR\b/, "||")
    |> String.replace(~r/\bNOT\b/, "!")
  end

  defp applies(%{include: include, exclude: exclude}, name, lookup) do
    any = fn patterns ->
      Enum.reduce(patterns, :no, &TypePattern.either(&2, matches(&1, name, lookup)))
    end

    included = if include == [], do: :yes, else: any.(include)
    TypePattern.both(included, TypePattern.negate(any.(exclude)))
  end

  defp matches(:unknown, _name, _lookup), do: :maybe

  defp matches(pattern, name, lookup),
    do: TypePattern.match(pattern, TypePattern.type(name), lookup)

  @doc """
  The methods that the advice of the aspects runs round, among the classes
  (`unit`) and methods (`function`) of the `elements`; `read` gives the
  bytes of a class, `places` those within a method.
  """
  @spec select(
          t(),
          [Element.t()],
          (Element.t() -> {:ok, binary()} | term()),
          (Element.t() -> [SdmapJavaArchive.Weaving.join_point()])
        ) :: result()
  def select(config, elements, read, places) do
    units = Enum.filter(elements, &(&1.type == "unit"))
    functions = Enum.filter(elements, &(&1.type == "function"))
    names = MapSet.new(units, & &1.key)

    {known, unknown} =
      Enum.split_with(config.aspects, &((&1.extends || &1.name) in names))

    {defined, pointcuts} = defined(known, units)
    java = Classes.index(units ++ defined, functions ++ pointcuts)
    types = Types.new(java)
    lookup = &Types.get(types, &1)

    aspects = for %{name: name} <- known, do: java.types[name]
    {advices, failed} = Advice.read(java, aspects, &find/2)
    throws = Advice.throws(advices, read)
    scopes = Map.new(known, &{&1.name, &1.scope})

    classes =
      for class <- units,
          woven = applies(config.weaver, class.key, lookup),
          woven != :no,
          do: {class, woven, Classes.methods(java, class)}

    methods = Enum.flat_map(classes, &elem(&1, 2))
    points = Advice.join_points(java, methods, throws)
    code = for {class, _woven, methods} <- classes, do: {class, Enum.reject(methods, &bridge?/1)}
    steps = Steps.index(java, types, code, places, {points, throws})

    classes = for {class, woven, all} <- classes, do: {class, woven, Enum.filter(all, &woven?/1)}
    fails? = fails(advices, Enum.flat_map(classes, &elem(&1, 2)))
    code = %{points: points, fails: fails?, steps: steps, lookup: lookup}

    %{
      selected:
        for(advice <- advices, do: selected(advice, classes, scopes[advice.aspect.key], code)),
      failed: failed,
      unknown: Enum.map(unknown, & &1.name),
      aspects: for(a <- known, id = java.types[a.extends || a.name].id, uniq: true, do: id)
    }
  end

  defp find(annotations, type), do: Enum.filter(annotations, &(&1["type"] == type))

  # The aspects that the files define, as classes with the pointcuts that
  # the abstract aspect leaves open.
  defp defined(aspects, units) do
    source = with [unit | _] <- units, do: unit.source

    aspects
    |> Enum.filter(& &1.extends)
    |> Enum.map(fn aspect ->
      class =
        Element.new("unit", source, aspect.name,
          attributes: %{"kind" => "class", "super" => aspect.extends}
        )

      pointcuts =
        for {name, text} <- aspect.pointcuts do
          annotation = %{"type" => @annotations <> "Pointcut", "values" => %{"value" => text}}

          Element.new("function", source, "#{aspect.name}##{name}()V",
            parent: class.id,
            attributes: %{"descriptor" => "()V", "annotations" => [annotation]}
          )
        end

      {class, pointcuts}
    end)
    |> Enum.unzip()
    |> then(fn {classes, pointcuts} -> {classes, Enum.concat(pointcuts)} end)
  end

  # Methods with code of their own; that of an advice is no execution of a
  # method, and AspectJ leaves out what the compiler of Java added.
  defp woven?(method) do
    access = method.attributes["access"] || []

    Classes.method_name(method) != "<clinit>" and
      not Enum.any?(~w(abstract native synthetic bridge), &(&1 in access)) and
      not Enum.any?(
        Classes.annotations(method),
        &String.starts_with?(&1["type"], @annotations)
      )
  end

  # AspectJ does not weave into what only calls the method it stands for.
  defp bridge?(method), do: "bridge" in (method.attributes["access"] || [])

  # Methods that never return, for the advice that runs after they do.
  defp fails(advices, methods) do
    if Enum.any?(advices, &(&1.phase == "after_returning")),
      do: for(m <- methods, not Reaching.returns?(m), into: MapSet.new(), do: m.id),
      else: MapSet.new()
  end

  defp selected(advice, classes, scope, %{lookup: lookup} = known) do
    each? = per_object?(advice.aspect)

    classes =
      for {class, woven, methods} <- classes,
          woven = TypePattern.both(woven, applies(scope, class.key, lookup)),
          woven != :no,
          do: {class, woven, methods}

    found = executions(advice, classes, known)
    {steps, open} = steps(advice, classes, known)

    %{
      advice: advice,
      methods:
        for({m, o, sure?} <- found, not match?({:unresolved, _}, o), do: {m, sure? and not each?}),
      steps: for({m, step, sure?} <- steps, do: {m, step, sure? and not each?}),
      reasons: Enum.uniq(for({_, {_, reason}, _} <- found, do: reason) ++ open)
    }
  end

  defp executions(advice, classes, %{lookup: lookup} = known) do
    for {class, woven, methods} <- classes,
        pointcut = Pointcut.on_code(advice.pointcut, class.key, lookup),
        not Pointcut.none?(pointcut),
        m <- methods,
        outcome = Pointcut.match(pointcut, known.points[m.id]),
        outcome != :no,
        returned = returned(advice, m, known.fails, lookup),
        returned != :no,
        do: {m, outcome, [outcome, woven, returned] == [:yes, :yes, :yes]}
  end

  defp steps(advice, classes, known) do
    if Pointcut.selects(advice.pointcut) == :execution do
      {[], []}
    else
      Steps.select(known.steps, advice, Map.new(classes, &{elem(&1, 0).key, elem(&1, 1)}))
    end
  end

  defp returned(%{phase: "after_returning"} = advice, method, fails, lookup),
    do: if(method.id in fails, do: :no, else: Advice.returned(advice, method, lookup))

  defp returned(_advice, _method, _fails, _lookup), do: :yes

  # An aspect for each object or flow (`perthis`, `percflow`) is there only
  # where its own pointcut was met.
  defp per_object?(aspect) do
    aspect
    |> Classes.annotations()
    |> find(@annotations <> "Aspect")
    |> Enum.any?(&((Classes.string(&1, "value") || "") =~ ~r/\A\s*per(this|target|cflow)/))
  end
end

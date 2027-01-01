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

  The advice and its pointcuts are read with `SdmapAspectJ.Advice`, inline
  or named by a `@Pointcut` method, and matched with
  `SdmapAspectJ.Pointcut`. What is known about the types in a pointcut
  comes from `SdmapJavaFlow.Types`.

  Only methods that the proxy reaches are linked: methods of beans that
  are not aspects themselves, as `SdmapSpring.Aspects` decides for the
  switch of `@EnableAspectJAutoProxy`, `<aop:aspectj-autoproxy/>` or
  Spring Boot's AOP auto-configuration. Where every method that the proxy
  reaches in a class is selected, the link goes to the class; where that
  holds for every Spring component of a package (at least two), to the
  package, with `scope: {"represented_by": {"framework": "spring"}}`.
  A method that a bean inherits, also a `default` method of an interface,
  is selected as Spring does: `execution`, `within` and `@within` go by
  the class that declares it, `bean`, `target` and `@target` by the bean.
  If the pointcut does not select it for every bean that runs it, the link
  names the classes of those beans (`scope.objects`).
  Behind a bean that is known by its interface, a repository of Spring
  Data or a lambda, the link goes to the code that runs: the method of the
  repository, also one that it inherits (`save`), of its fragment's class,
  or of the lambda. A pointcut sees the class of the proxy there, which is
  in the package of the interface only if that is not public. Where a bean
  may be of one of several classes, the links to each are heuristic.
  So are those of an aspect that is a bean only under a condition
  (`SdmapJavaFlow.Conditions`).
  `order` comes from `@Order` on the aspect. A selection that depends on
  the run (`this`, `target`, `args`, `@target`, `@args`, or a declaring
  type that only a super-type matches), or on something not known, gives
  heuristic links: to the class, if that holds for all of its methods, else
  to the methods.

  Spring checks `bean()` when it creates the bean, up to the first method
  that is selected, and takes it as true for the others when they are
  called. So in a class with a selected method, others are possible where
  only a `bean()` rules them out.

  Spring XML declares advice too (`SdmapSpring.XmlAop`): `<aop:config>`
  needs no switch, and its advice is selected and linked in the same way,
  with `order` from the XML. A `<tx:advice>` gives `transactions` instead of
  links, for the interceptor that `SdmapSpring.Aspects` has: with the
  settings for the name of the method, `binding: pattern`.

  So is the advice of advisors, and of proxies that the application makes
  itself (`SdmapSpring.Advisors`, `SdmapSpring.HandMadeProxies`). One link
  for all Spring beans stands for an advisor without a pointcut, or whose
  pointcut only its own code knows (possible).

  Whether an advice goes on to the method (`proceeds`) comes from its code
  (`SdmapAspectJ.Advice.proceeds/3`): `@Around` advice calls `proceed()` always,
  possibly or never, and `@Before` advice that always throws never does.
  `@AfterReturning` advice is not linked where the method never returns, or
  never returns what the advice takes (`returning`).

  An aspect that AspectJ's own compiler built is not Spring's: it is woven
  into the code, as the `jar` analyzer finds it, and gets no link here. One
  that `META-INF/aop.xml` names may be woven while classes load; it gets a
  link here only if Spring applies it too.

  Warnings: `aspect_on_library_bean` for a pointcut that selects a bean by
  its name whose class the map does not hold;
  `unresolved_pointcut` for a pointcut that does not parse, or
  that needs `cflow`, `if()` or another designator that Spring AOP does
  not support (nothing is linked: Spring never runs the advice), or that
  names an unknown pointcut (what the rest of it selects is possible; if
  the rest limits nothing, nothing is linked);
  `aspect_not_enabled` for aspects without a switch, or that are not
  beans; `aspect_not_supported` for XML advice whose bean or method is not
  known, for an `<aop:config>` in a file that nothing loads, for an advisor
  or a proxy with an advice or an object that is not known, and for an
  interceptor that none of them has.
  """

  alias SdmapAspectJ.{Advice, LoadTime, Pointcut}
  alias SdmapJavaArchive.ClassFile
  alias SdmapJavaFlow.{Reaching, Types}
  alias SdmapSdk.{Aspect, Diagnostic, Element, Enrichment, Link}
  alias SdmapSdk.Aspect.Index
  alias SdmapSpring.{Advisors, Aspects, Beans, Java, Proxied, SpringData, WebAspects, XmlAop}

  @order "org.springframework.core.annotation.Order"
  # The types of Spring's infrastructure for AOP, which it never proxies.
  @infrastructure ["org.aopalliance.", "org.springframework.aop."]
  @spring_scope %{"represented_by" => %{"framework" => "spring"}}

  @typedoc """
  What the analysis adds to the map; `transactions` as
  `SdmapSpring.Aspects.analyze/6` takes them.
  """
  @type result :: %{
          links: [Link.t()],
          transactions: [{String.t(), SdmapSpec.Id.t(), keyword()}],
          enrichments: [Enrichment.t()],
          diagnostics: [Diagnostic.t()]
        }

  @typedoc "A file of the artifact: its path and content."
  @type file :: %{path: String.t(), content: binary()}

  @doc """
  The `intercepts` links, the steps `proceed` of the advice and the
  warnings of the `@Aspect` beans among the artifact's `classes` and of the
  advice in its Spring XML; `read` gives a class's bytes, `files` are the
  artifact's files (for XML), `values` the configuration.
  """
  @spec analyze(
          Java.t(),
          [Element.t()],
          Proxied.t(),
          WebAspects.reader(),
          [file()],
          SdmapSpringConfig.Values.t()
        ) ::
          result()
  def analyze(java, classes, proxied, read, files, values) do
    aspects =
      Enum.filter(classes, &(Advice.aspect?(java, &1, finder(java)) and not woven?(&1, read)))

    xml = xml(files)
    loaded = loaded(java, files)
    switches = Aspects.switches(java, classes, values)
    setup = switches.aop || autoproxy(xml, switches.xml_aop)
    {in_xml, problems} = XmlAop.read(java, proxied)
    advisors = Advisors.read(java, classes, proxied, read)
    {applied, own_setup, warnings} = advisors(java, advisors, setup, switches)
    declared = in_xml ++ applied

    unread =
      problems ++ warnings ++ not_loaded(java, classes, xml) ++ unused(java, advisors, in_xml)

    {aspects, off} = if setup, do: {aspects, []}, else: {[], not_enabled(aspects, loaded)}

    if aspects == [] and declared == [] do
      %{links: [], transactions: [], enrichments: [], diagnostics: unread ++ off}
    else
      found = %{
        aspects: aspects,
        loaded: loaded,
        declared: declared,
        applied: MapSet.new(in_xml, &(&1.aspect && &1.aspect.key))
      }

      result = advise(java, advisors.proxied, read, found, setup || own_setup || switches.xml_aop)
      %{result | diagnostics: sort_diagnostics(unread ++ off ++ result.diagnostics)}
    end
  end

  # The advice of advisors, which needs a bean that creates proxies for them:
  # that of `@Aspect`, of `<aop:config>`, or one of its own, whose setup is
  # given too; that of proxies made by hand, which have their own; and the
  # warnings.
  defp advisors(java, found, setup, switches) do
    creator = found.creator && %{switches.xml_aop | proxy: found.creator}
    by_hand = for a <- found.by_hand, do: Map.put(a, :setup, %{switches.xml_aop | proxy: a.proxy})

    unknown =
      for {place, why} <- found.problems,
          do: at(java, place, :aspect_not_supported, why <> "; it is not linked")

    if setup || creator || XmlAop.config?(java.xml_aop) do
      computed =
        for {place, why} <- found.computed, do: at(java, place, :unresolved_pointcut, why)

      {found.advisors ++ by_hand, creator, unknown ++ computed}
    else
      why = "is an advisor, but nothing makes proxies for it (@EnableAspectJAutoProxy)"
      off = for place <- found.places, do: at(java, place, :aspect_not_enabled, why)
      {by_hand, nil, unknown ++ off}
    end
  end

  # The interceptors that no advice comes from.
  defp unused(java, found, in_xml) do
    used =
      for %{method: %{id: id}} <- found.advisors ++ found.by_hand ++ in_xml,
          into: MapSet.new(),
          do: id

    for {place, ids} <- found.interceptors, not Enum.any?(ids, &(&1 in used)) do
      why = "is an interceptor that no advisor or proxy in the map has; its advice is not linked"
      at(java, place, :aspect_not_supported, why)
    end
  end

  defp at(java, {place, name}, code, why) do
    why = if name, do: "#{name} #{why}", else: why

    if is_binary(place),
      do: XmlAop.warning(java, place, code, why),
      else: warning(code, "#{place.key}: #{why}", place)
  end

  # An aspect that AspectJ's compiler built is woven into the code where it
  # applies (the `jar` analyzer links it), and Spring leaves it alone.
  defp woven?(class, read) do
    with {:ok, bytes} <- read.(class),
         {:ok, %{woven: %{}}} <- ClassFile.parse(bytes),
         do: true,
         else: (_ -> false)
  end

  # The aspects that `META-INF/aop.xml` names, and those above them: AspectJ
  # may weave them while classes load, whatever Spring does (the `jar`
  # analyzer links them).
  defp loaded(java, files) do
    found = for f <- files, LoadTime.file?(f.path), is_binary(f.content), do: {f.path, f.content}

    for a <- LoadTime.read(found).aspects,
        aspect = java.types[a.extends || a.name],
        c <- Java.hierarchy(java, aspect),
        into: MapSet.new(),
        do: c.key
  end

  # Spring also takes annotations of AspectJ as meta-annotations.
  defp finder(java), do: &Java.find(java, &1, &2)

  defp sort_diagnostics(diagnostics),
    do: diagnostics |> Enum.uniq() |> Enum.sort_by(&{&1.location["element"], &1.message})

  ## Switches and files that nothing loads

  defp xml(files) do
    for f <- files,
        String.ends_with?(String.downcase(f.path), ".xml"),
        is_binary(f.content),
        do: f
  end

  # `<aop:aspectj-autoproxy/>` switches it on as `@EnableAspectJAutoProxy`
  # does.
  defp autoproxy(xml, setup) do
    if Enum.any?(xml, &String.contains?(&1.content, ":aspectj-autoproxy")) do
      class_proxies? =
        Enum.any?(xml, &(&1.content =~ ~r/aspectj-autoproxy[^>]*proxy-target-class="true"/))

      if class_proxies?, do: %{setup | proxy: :class}, else: setup
    end
  end

  defp not_loaded(java, classes, xml) do
    loaded = MapSet.new(java.xml_aop, fn {file, _, _} -> file end)
    why = "<aop:config> is in a file that nothing in the map loads; its advice is not linked"

    # A JAR of sources has no class that could load it.
    for f <- xml,
        classes != [],
        f.entry not in loaded,
        String.contains?(f.content, ":config") and String.contains?(f.content, "/schema/aop"),
        do: XmlAop.warning(java, f.path, :aspect_not_supported, why)
  end

  defp short(type), do: type |> String.split(".") |> List.last()

  defp not_enabled(aspects, loaded),
    do: for(a <- aspects, a.key not in loaded, do: not_enabled(a))

  defp not_enabled(aspect) do
    warning(
      :aspect_not_enabled,
      "#{aspect.key}: @Aspect is not switched on (@EnableAspectJAutoProxy, " <>
        "or Spring Boot with aspectjweaver)",
      aspect
    )
  end

  ## Advice

  defp advise(java, proxied, read, %{aspects: aspects, loaded: loaded} = found, setup) do
    # Spring makes no proxy for a bean whose methods are advice.
    aspect_keys = MapSet.new(aspects, & &1.key) |> MapSet.union(found.applied)
    bean_keys = MapSet.new(Proxied.classes(proxied), & &1.key)

    {bean_aspects, other_aspects} = Enum.split_with(aspects, &(&1.key in bean_keys))
    extended = for a <- bean_aspects, c <- Java.hierarchy(java, a), into: MapSet.new(), do: c.key

    not_beans =
      for a <- other_aspects,
          a.key not in extended and a.key not in loaded,
          do: warning(:aspect_not_enabled, "#{a.key}: an @Aspect that is not a bean", a)

    {advices, failed} = Advice.read(java, bean_aspects, finder(java))
    aspects = Map.new(bean_aspects, &{&1.id, of_aspect(java, &1)})
    advices = for a <- advices, do: Map.merge(a, aspects[a.aspect.id])

    {declared, unread} = declared(java, found.declared)

    failed =
      for {advice, reason} <- failed ++ unread,
          do: unresolved(java, advice, "does not parse: #{reason}")

    {transactions, declared} = Enum.split_with(declared, &is_map_key(&1, :transactions))

    types = Java.described_types(java)
    {advices, steps} = Advice.proceeds(java, types, advices ++ declared)
    advices = Enum.map(advices ++ transactions, &Map.put_new(&1, :setup, setup))
    pointcuts = for a <- advices, p <- pointcuts(a.pointcut), do: %{a | pointcut: p}
    throws = Advice.throws(pointcuts, read)
    returned? = Enum.any?(advices, &(&1.phase == "after_returning"))
    fails? = if returned?, do: &(not Reaching.returns?(&1)), else: fn _ -> false end
    lookup = &SpringData.type(&1, fn name -> Types.get(types, name) end)

    beans =
      Enum.reject(
        proxied.beans,
        &(&1.class.key in aspect_keys or infrastructure?(java, &1.class))
      )

    targets = &targets(java, &1, lookup, &2, {throws, fails?})
    places = places(java, advices, beans, targets)

    {links, warnings} =
      advices
      |> Enum.map(&advice_links(java, &1, places_of(places, &1), lookup))
      |> Enum.unzip()

    library = Enum.map(advices, &library(java, &1, proxied.library, lookup))
    {links, transactions} = links |> List.flatten() |> Enum.split_with(&is_struct(&1, Link))

    %{
      links: links |> unique() |> Enum.sort_by(&Link.sort_key/1),
      transactions: outermost(transactions),
      enrichments: steps(java, steps),
      diagnostics: not_beans ++ failed ++ List.flatten([library | warnings])
    }
  end

  # The advice in XML with its pointcuts, and that whose pointcut does not
  # parse.
  defp declared(java, declared) do
    {read, unread} =
      declared
      |> Enum.map(&prepared(java, &1))
      |> Enum.split_with(&match?({:ok, _}, &1))

    {for({:ok, advice} <- read, do: advice), for({:error, u} <- unread, do: u)}
  end

  # An advisor's pointcut is a tree (`SdmapSpring.Advisors`), whose
  # expressions are prepared; a tree that is one expression is that.
  defp prepared(java, %{pointcut: {op, _, _} = tree} = advice) when op in [:and, :or] do
    case prepared_tree(java, tree) do
      {:ok, tree} -> {:ok, with_tree(advice, tree)}
      {:error, {_, reason}} -> {:error, {advice, reason}}
    end
  end

  defp prepared(java, %{pointcut: {:expression, _}} = advice),
    do: Advice.declared(java, Map.delete(advice, :pointcut), finder(java))

  defp prepared(_java, %{pointcut: leaf} = advice),
    do: {:ok, with_tree(advice, Advisors.prepare(leaf))}

  defp prepared(java, advice), do: Advice.declared(java, advice, finder(java))

  defp with_tree(advice, tree), do: Map.merge(advice, %{pointcut: {:tree, tree}, proceeds: nil})

  defp prepared_tree(java, {op, a, b}) when op in [:and, :or] do
    with {:ok, a} <- prepared_tree(java, a),
         {:ok, b} <- prepared_tree(java, b),
         do: {:ok, {op, a, b}}
  end

  defp prepared_tree(java, {:expression, text}) do
    leaf = %{method: nil, arg_names: nil, expression: text}

    with {:ok, %{pointcut: pointcut}} <- Advice.declared(java, leaf, finder(java)),
         do: {:ok, {:prepared, pointcut}}
  end

  defp prepared_tree(_java, leaf), do: {:ok, Advisors.prepare(leaf)}

  defp infrastructure?(java, class),
    do: Enum.any?(WebAspects.supertypes(java, class), &String.starts_with?(&1, @infrastructure))

  # The pointcuts in the language of AspectJ.
  defp pointcuts({:tree, tree}), do: expressions(tree)
  defp pointcuts(pointcut), do: [pointcut]

  defp expressions({:prepared, pointcut}), do: [pointcut]
  defp expressions({op, a, b}) when op in [:and, :or], do: expressions(a) ++ expressions(b)
  defp expressions(_leaf), do: []

  # Of several transactions round the same methods, the one that surely
  # runs, and of these the first by its order.
  defp outermost(transactions) do
    transactions
    |> Enum.sort_by(fn {_, to, o} ->
      {to, o[:heuristic] == true, o[:order] || :none, o[:pattern]}
    end)
    |> Enum.uniq_by(&elem(&1, 1))
  end

  # Two aspects may have the same advice of a super class.
  defp unique(links) do
    links
    |> Enum.sort_by(&{&1.attributes["heuristic"] == true, &1.attributes["order"] || :none})
    |> Enum.uniq_by(&Link.sort_key/1)
  end

  @doc """
  Where advice goes on to what it intercepts, the nodes by the id of the method, as
  steps of its control flow; where AspectJ may weave it too, the `jar` analyzer has them.
  """
  @spec steps(Java.t(), %{String.t() => [non_neg_integer()]}) :: [Enrichment.t()]
  def steps(java, places) do
    for {id, nodes} <- Enum.sort(places), not proceeds?(java.by_id[id]) do
      steps = for i <- nodes, do: %{"layer" => "spring", "kind" => "proceed", "nodes" => [i]}
      Enrichment.new(id, attributes: %{"steps" => steps})
    end
  end

  defp proceeds?(method),
    do: Enum.any?(method.attributes["steps"] || [], &(&1["kind"] == "proceed"))

  ## Join points

  # The beans with the methods that their proxy reaches, also inherited
  # ones, each as the code that runs, the method that declares it and its
  # join point; `whole` tells whether a link to the class stands for exactly
  # its own.
  defp targets(java, beans, lookup, setup, {throws, fails?}) do
    index = Index.new(java.by_id, [])

    reached =
      for bean <- beans,
          methods = Aspects.reached(java, bean, setup),
          methods != [],
          do: %{bean | methods: methods}

    # Each once, however many beans inherit it.
    methods = for %{methods: methods} <- reached, m <- methods, uniq: true, do: m

    join_points =
      methods
      |> Enum.map(&elem(&1, 1))
      |> Enum.uniq()
      |> then(&Advice.join_points(java, &1, throws))

    failing = for {m, _} <- methods, fails?.(m), into: MapSet.new(), do: m.id

    for %{class: class, methods: methods} = bean <- reached do
      own = for {m, _} <- methods, m.parent == class.id, do: m.id

      Map.merge(bean, %{
        type: type(bean, lookup),
        methods: for({m, declared} <- methods, do: {m, declared, join_points[declared.id]}),
        failing: failing,
        whole: bean.kind == :class and own != [] and Aspects.covers?(index, class.id, own, setup)
      })
    end
  end

  # The type that a pointcut sees: the class, or of a bean that is known by
  # its interface the class of the proxy that stands for it, which is in the
  # package of the interface unless that is public, and has no annotations.
  defp type(%{kind: :class, class: class}, lookup), do: {class.key, lookup}

  defp type(%{class: %{key: key} = interface}, lookup) do
    public? = "public" in (interface.attributes["access"] || [])
    name = if(public?, do: "jdk.proxy2", else: package(key)) <> ".$Proxy"
    known = lookup.(key)

    proxy =
      Map.merge(known, %{
        supertypes: [name | known.supertypes],
        subtypes: [],
        annotations: [],
        methods: [],
        final: true,
        interface: false
      })

    {name, fn type -> if type == name, do: proxy, else: lookup.(type) end}
  end

  ## Links

  # What each advice may select, as far as the proxies of its setup reach:
  # all beans, or for a proxy made by hand only the class of its object.
  defp places(java, advices, beans, targets) do
    keys = for %{object: key} <- advices, uniq: true, do: key
    wrapped = Enum.map(keys, &Proxied.object(java, java.types[&1]))
    known = MapSet.new(beans, & &1.class.key)
    running = Proxied.running(beans ++ Enum.reject(wrapped, &(&1.class.key in known)))

    advices
    |> Enum.map(&{is_map_key(&1, :object), &1.setup})
    |> Enum.uniq()
    |> Map.new(fn
      {true, setup} = key ->
        targets = Map.new(targets.(wrapped, setup), &{&1.class.key, &1})
        {key, %{targets: targets, packages: [], running: running}}

      {false, setup} = key ->
        targets = targets.(beans, setup)
        packages = packages(java, targets, setup)
        {key, %{targets: targets, packages: packages, running: Proxied.running(beans)}}
    end)
  end

  defp places_of(places, %{object: key, setup: setup}),
    do: Map.update!(places[{true, setup}], :targets, &List.wrap(&1[key]))

  defp places_of(places, advice), do: places[{false, advice.setup}]

  defp advice_links(java, %{setup: setup} = advice, places, lookup) do
    case Enum.flat_map(pointcuts(advice.pointcut), &Pointcut.unsupported/1) do
      [] ->
        selected =
          for t <- places.targets,
              outcomes = select(java, advice.pointcut, t),
              outcomes = returning(advice, t, outcomes, lookup),
              outcomes != [],
              do: {t, outcomes}

        possible = for {_, o} <- selected, {_, {:maybe, reason}} <- o, uniq: true, do: reason
        unresolved = for {_, o} <- selected, {_, {:unresolved, r}} <- o, uniq: true, do: r

        warnings =
          Enum.map(possible, &possible(java, advice, &1)) ++
            Enum.map(unresolved, &unresolved(java, advice, &1))

        {everywhere, selected} = everywhere(java, advice, selected, setup)

        links =
          for {advice, selected} <- by_transaction(advice, selected),
              do: links(java, advice, selected, places, setup)

        links = everywhere ++ links

        {links, warnings}

      names ->
        {[], Enum.map(names, &unsupported(java, advice, &1))}
    end
  end

  # One link for all beans, where a class proxy reaches every method and the
  # pointcut leaves none out, or where only its code can say; and what is
  # selected beyond the methods of the classes and repositories that Spring
  # components represent, such as inherited ones.
  defp everywhere(java, %{pointcut: {:tree, tree}} = advice, selected, %{proxy: :class} = setup)
       when not is_map_key(advice, :object) and (tree == :all or elem(tree, 0) == :code) and
              selected != [] do
    # A call of an abstract method of a repository runs its bean.
    rules = Map.update!(Aspects.method_scope(setup), "access_none", &List.delete(&1, "abstract"))

    represented =
      for {_, outcomes} <- selected, {{m, _, _}, _} <- outcomes, uniq: true, do: m.parent

    represented =
      for id <- represented,
          %{type: "unit"} = class <- [java.by_id[id]],
          Beans.stereotypes(java, class) != [],
          into: MapSet.new(),
          do: id

    covered? = fn {{m, _, _}, _} -> m.parent in represented and Index.counts?(m, rules) end

    others =
      for {target, outcomes} <- selected,
          [_ | _] = rest <- [Enum.reject(outcomes, covered?)],
          do: {target, rest}

    options = [scope: Map.put(@spring_scope, "methods", rules), heuristic: tree != :all]
    all = for {_source, artifact} <- java.artifacts, do: link(advice, artifact.id, setup, options)
    {all, others}
  end

  defp everywhere(_java, _advice, selected, _setup), do: {[], selected}

  # What a `<tx:advice>` selects, for each of its settings on its own.
  defp by_transaction(%{transactions: settings_of} = advice, selected) do
    settings =
      for({_, outcomes} <- selected, {{m, _, _}, _} <- outcomes, do: Java.method_name(m))
      |> Enum.uniq()
      |> Map.new(&{&1, settings_of.(&1)})

    for {target, outcomes} <- selected,
        {found, own} <-
          Enum.group_by(outcomes, fn {{m, _, _}, _} -> settings[Java.method_name(m)] end),
        found != nil do
      {found, {target, own}}
    end
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
    |> Enum.sort()
    |> Enum.map(fn {found, own} -> {Map.put(advice, :settings, found), own} end)
  end

  defp by_transaction(advice, selected), do: [{advice, selected}]

  # What an advisor's tree selects.
  defp select(java, {:tree, tree}, target) do
    tree
    |> Advisors.select(target, java, &select(&1, target))
    |> only(Proxied.sure?(target))
  end

  defp select(_java, pointcut, target), do: select(pointcut, target)

  # The methods of a target that a pointcut may select, with the outcome:
  # possible where it is not so for every bean that the target may be.
  defp select(pointcut, %{names: names} = target) do
    if Pointcut.uses?(pointcut, :bean),
      do:
        names
        |> Enum.map(fn {n, sure?} -> pointcut |> select_named(target, n) |> only(sure?) end)
        |> together(),
      else: pointcut |> outcomes(target, nil) |> only(Proxied.sure?(target))
  end

  defp select_named(pointcut, target, name) do
    selected = outcomes(pointcut, target, name)

    if selected == [] or length(selected) == length(target.methods) do
      selected
    else
      known = MapSet.new(selected, &elem(&1, 0))
      others = outcomes(pointcut, target, :unknown)
      selected ++ for({m, _} <- others, m not in known, do: {m, :maybe})
    end
  end

  defp only(outcomes, true), do: outcomes
  defp only(outcomes, false), do: for({m, o} <- outcomes, do: {m, possibly(o)})

  # The outcomes for several beans of a class.
  defp together([outcomes]), do: outcomes

  defp together(several) do
    several
    |> Enum.concat()
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
    |> Enum.map(fn {m, [o | _] = outcomes} ->
      if length(outcomes) == length(several),
        do: {m, Enum.find(outcomes, :yes, &(&1 != :yes))},
        else: {m, possibly(o)}
    end)
  end

  # The outcomes for `@AfterReturning` advice: only of methods that return,
  # and that may return what the advice takes.
  defp returning(%{phase: "after_returning"} = advice, target, outcomes, lookup) do
    for {{m, declared, _} = method, o} <- outcomes,
        m.id not in target.failing,
        returned = Advice.returned(advice, declared, lookup),
        returned != :no,
        do: {method, if(returned == :yes, do: o, else: possibly(o))}
  end

  defp returning(_advice, _target, outcomes, _lookup), do: outcomes

  defp possibly(:yes), do: :maybe
  defp possibly(outcome), do: outcome

  defp outcomes(pointcut, %{class: class, type: {type, lookup}} = target, bean) do
    # The type alone rules out most beans; behind a proxy, `@within` goes by
    # the interface that declares the method.
    if target.kind == :class and
         pointcut |> Pointcut.on_class(type, bean, lookup) |> Pointcut.none?() do
      []
    else
      target.methods
      |> Enum.chunk_by(fn {_, declared, _} -> owner(declared) end)
      |> Enum.flat_map(fn [{_, declared, _} | _] = methods ->
        declaring = declaring(target.kind, owner(declared), class.key)
        pointcut |> Pointcut.on_class(type, bean, lookup, declaring) |> matched(methods)
      end)
    end
  end

  defp declaring(:interface, owner, _class), do: {:proxy, owner}
  defp declaring(:class, class, class), do: nil
  defp declaring(:class, owner, _class), do: owner

  # The type that declares a method, which the map does not hold for one that
  # a repository inherits from Spring Data.
  defp owner(%{attributes: %{"inherited" => [type | _]}}), do: type
  defp owner(method), do: method.key |> String.split("#") |> hd()

  defp matched(pointcut, methods) do
    for {_, _, join_point} = m <- methods,
        o = Pointcut.match(pointcut, join_point),
        o != :no,
        do: {m, o}
  end

  # A link to a package (its Spring components) or a class where the
  # pointcut surely selects exactly the methods that the link stands for,
  # or possibly each of a class, else a link to each selected method. A
  # method that several beans run, by inheritance, gets one link, as
  # `SdmapSpring.Proxied.for_beans/3` says.
  defp links(java, advice, selected, %{packages: packages, running: running}, setup) do
    by_class = selected |> chosen(running) |> Enum.group_by(fn {m, _} -> m.parent end)
    selected = Enum.filter(selected, fn {target, _} -> target.kind == :class end)
    beans = MapSet.new(selected, fn {%{class: class}, _} -> class.id end)
    elsewhere = for {id, methods} <- by_class, id not in beans, m <- methods, do: m

    selected =
      for {target, _} <- selected,
          [_ | _] = outcomes <- [Enum.sort_by(by_class[target.class.id] || [], &elem(&1, 0).key)],
          do: {target, outcomes, whole(target, outcomes)}

    whole = for {t, _, :yes} <- selected, do: t.class.id
    packages = for {id, classes} <- packages, classes -- whole == [], do: id
    scope = Map.put(@spring_scope, "methods", Aspects.method_scope(setup))
    in_package? = &(&1.parent in packages and component?(java, &1))

    others =
      for {%{class: class}, _, _} = s <- selected,
          not in_package?.(class),
          link <- class_links(advice, s, setup),
          do: link

    for(p <- packages, do: link(advice, p, setup, scope: scope)) ++
      others ++ method_links(advice, elsewhere, setup)
  end

  # The code of the selected methods, each with whether that is sure for all
  # the beans it is selected for, and their classes if other beans run it too.
  defp chosen(selected, running) do
    chosen =
      for {%{class: class}, outcomes} <- selected,
          {{m, _, _}, o} <- outcomes,
          not match?({:unresolved, _}, o),
          do: {m, {class.key, o == :yes}}

    chosen
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
    |> Map.new(fn {m, beans} -> {m, Proxied.for_beans(running, m.id, beans)} end)
  end

  defp class_links(advice, {_, outcomes, nil}, setup), do: method_links(advice, outcomes, setup)

  defp class_links(advice, {%{class: class}, _, whole}, setup) do
    scope = %{"methods" => Aspects.method_scope(setup)}
    [link(advice, class.id, setup, scope: scope, heuristic: whole == :maybe)]
  end

  defp method_links(advice, outcomes, setup) do
    for {m, {sure?, objects}} <- outcomes do
      scope = if objects, do: %{"objects" => objects}
      link(advice, m.id, setup, heuristic: not sure?, scope: scope)
    end
  end

  # Whether one link to the class says the same as links to its methods.
  defp whole(target, outcomes) do
    own = Enum.count(target.methods, fn {m, _, _} -> m.parent == target.class.id end)

    if target.whole and length(outcomes) == own do
      case outcomes |> Enum.map(&elem(&1, 1)) |> Enum.uniq() do
        [{true, nil}] -> :yes
        [{false, nil}] -> :maybe
        _ -> nil
      end
    end
  end

  # The packages with at least two Spring components among the targets,
  # each with the ids of all components whose methods a link to the package
  # with `@spring_scope` stands for.
  defp packages(java, targets, setup) do
    index = Index.new(java.by_id, [])
    scope = %{"methods" => Aspects.method_scope(setup)}

    for %{kind: :class, class: class} <- targets,
        component?(java, class),
        match?(%{type: "namespace"}, java.by_id[class.parent]),
        uniq: true do
      class.parent
    end
    |> Enum.map(fn package_id ->
      classes =
        index
        |> Index.places(Link.new("intercepts", "", package_id, %{"scope" => scope}))
        |> Enum.map(&java.by_id[&1].parent)
        |> Enum.uniq()
        |> Enum.filter(&component?(java, java.by_id[&1]))

      {package_id, classes}
    end)
    |> Enum.filter(fn {_, classes} -> length(classes) >= 2 end)
  end

  # A class that a Spring component represents: a stereotype bean.
  defp component?(java, %Element{type: "unit"} = class),
    do: class.attributes["kind"] == "class" and Beans.stereotypes(java, class) != []

  defp component?(_java, _element), do: false

  defp bound(%{object: _key}), do: "registration"
  defp bound(%{pointcut: {:tree, :all}}), do: "global"
  defp bound(_advice), do: "pattern"

  defp link(advice, to, setup, opts) do
    options = [
      phase: advice.phase,
      mechanism: if(setup.proxy == :woven, do: "weaving", else: "proxy"),
      binding: bound(advice),
      stage: "invocation",
      pattern: advice.expression,
      order: advice.order,
      heuristic: opts[:heuristic] || setup.heuristic || advice[:conditional],
      proceeds: advice.proceeds,
      scope: opts[:scope]
    ]

    case advice do
      %{settings: settings} when settings == %{} -> {"transaction", to, options}
      %{settings: s} -> {"transaction", to, [{:settings, %{"transaction" => s}} | options]}
      %{method: method} -> Aspect.intercepts(method.id, to, options)
    end
  end

  # What its aspect gives all advice.
  defp of_aspect(java, aspect),
    do: %{order: order(java, aspect), conditional: aspect.key in java.conditional}

  defp order(java, aspect) do
    java
    |> Java.hierarchy(aspect)
    |> Enum.flat_map(&Java.annotations/1)
    |> Enum.filter(&(&1["type"] == @order))
    |> Enum.flat_map(&Java.values(&1, "value"))
    |> Enum.find(&is_integer/1)
  end

  defp package(class_key) do
    class_key |> String.split(".") |> Enum.drop(-1) |> Enum.join(".")
  end

  ## Diagnostics

  defp possible(java, advice, reason),
    do: pointcut(java, advice, "(#{reason}); what the rest of it selects is linked as possible")

  defp unresolved(java, advice, reason),
    do: pointcut(java, advice, "(#{reason}); nothing is linked where it depends on that")

  defp unsupported(java, advice, name),
    do: pointcut(java, advice, "(#{name}); Spring never runs such advice, so nothing is linked")

  # The beans that a pointcut selects by their name, but whose methods the
  # map does not hold.
  defp library(_java, %{pointcut: {:tree, _}}, _beans, _lookup), do: []

  defp library(java, %{pointcut: pointcut} = advice, beans, lookup) do
    none? = fn type, bean ->
      pointcut |> Pointcut.on_class(type, bean, lookup) |> Pointcut.none?()
    end

    names =
      for %{name: name, type: type} <- beans,
          Pointcut.unsupported(pointcut) == [],
          none?.(type, nil) and not none?.(type, name),
          uniq: true,
          do: "#{name} (#{short(type)})"

    if names == [] do
      []
    else
      [
        about(
          java,
          advice,
          :aspect_on_library_bean,
          "runs round methods of beans whose classes the map does not hold, and is not linked " <>
            "to them: #{names |> Enum.sort() |> Enum.join(", ")}"
        )
      ]
    end
  end

  defp pointcut(java, advice, why) do
    about(
      java,
      advice,
      :unresolved_pointcut,
      "has the pointcut #{inspect(advice.expression)}, which cannot be resolved #{why}"
    )
  end

  defp about(_java, %{aspect: %{key: key} = aspect, method: method}, code, message),
    do: warning(code, "#{key}: #{Java.method_name(method)} #{message}", aspect)

  defp about(java, %{file: file}, code, message),
    do: XmlAop.warning(java, file, code, "<tx:advice> #{message}")

  defp warning(code, message, class),
    do:
      Diagnostic.warning(code, message, %{
        "source" => class.source,
        "item" => "artifact",
        "element" => class.id
      })
end

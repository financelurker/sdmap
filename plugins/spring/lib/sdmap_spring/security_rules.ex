# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapSpring.SecurityRules do
  @moduledoc """
  The URL rules of Spring Security, as cross-cutting behaviour (see the
  specification's "Cross-cutting behaviour"): for each HTTP endpoint, the
  rule that guards it, as a target of the framework interceptor
  `aspect spring security` (see `SdmapSpring.Aspects`), with
  `phase: before`, `mechanism: pipeline` and `side: in`.

  The rules are read from the code that builds the filter chains, call by
  call in bytecode order, the lambdas it passes included:

    * a `@Bean` method that returns a `SecurityFilterChain` (a
      `SecurityWebFilterChain` in a reactive application), with
      `securityMatcher(…)` for the requests of the chain and
      `authorizeHttpRequests(…)` for its rules;
    * `configure(HttpSecurity)` of a `WebSecurityConfigurerAdapter`
      (Spring Security 5), with `antMatcher(…)`, `authorizeRequests()`,
      `antMatchers`, `mvcMatchers` and `regexMatchers`;
    * `authorizeExchange(…)` with `pathMatchers` and `anyExchange` in
      WebFlux.

  A matcher (`requestMatchers`, `antMatchers`, `mvcMatchers`,
  `pathMatchers`, optionally with an `HttpMethod`, or `anyRequest`,
  `anyExchange`) opens a rule; the next access call (`permitAll`,
  `hasRole`, `access`, …) closes it. Paths of `web.ignoring()` (a
  `WebSecurityCustomizer` bean, or `configure(WebSecurity)`) have no
  security at all.

  Spring takes the first chain whose matcher fits a request (by `@Order`),
  and in it the first rule whose matcher fits. A rule whose patterns cover
  the endpoint (`SdmapSpec.Pattern.covers?/3`) decides; one that only meets
  it (such as `/admin/**` for `/{page}`) may decide, so the search goes
  on. An endpoint gets one link: to the first rule that decides, or else
  to the first that may. The other rules that may apply instead, and
  ignored paths that meet the endpoint (`access: ignored`), are listed in
  Spring's order in the setting `candidates`, each with its `access`,
  `roles` or `authorities`, `pattern` (for a rule of every request, its
  chain's), `method` and `chain`. The link is heuristic if it has
  candidates, if its chain may not take the request, if chains have no
  distinct `@Order`, or if an earlier rule's matcher is computed (the
  warning `unresolved_pattern`).

  The settings under `security`: `access` (`permit_all`, `deny_all`,
  `authenticated`, `anonymous`, `fully_authenticated`, `remember_me`,
  `has_role`, `has_any_role`, `has_authority`, `has_any_authority`,
  `has_ip_address`, or `custom` for `access(…)` and negated rules),
  `roles` or `authorities`, `rule` (the expression of `access(…)` or
  `hasIpAddress(…)`), `method` (the HTTP method the rule is limited to),
  `chain` (the `@Bean` method, if there are several chains),
  `candidates` (see above) and
  `default: true` for the chain that Spring Boot sets up when the
  application defines none (every request `authenticated`).
  """

  alias SdmapJavaArchive.ClassFile
  alias SdmapSdk.{Diagnostic, Element}
  alias SdmapSpec.Contract
  alias SdmapSpring.{Beans, Java, PathPatterns, WebAspects}

  @web "org.springframework.security.config.annotation.web."
  @http_security @web <> "builders.HttpSecurity"
  @matcher_configurer @web <> "builders.HttpSecurity$RequestMatcherConfigurer"
  @ignored @web <> "builders.WebSecurity$IgnoredRequestConfigurer"
  @authorize @web <> "configurers.AuthorizeHttpRequestsConfigurer$"
  @expression @web <> "configurers.ExpressionUrlAuthorizationConfigurer$"
  @server "org.springframework.security.config.web.server.ServerHttpSecurity"
  @adapter @web <> "configuration.WebSecurityConfigurerAdapter"
  @customizer @web <> "configuration.WebSecurityCustomizer"
  @chain "org.springframework.security.web.SecurityFilterChain"
  @web_chain "org.springframework.security.web.server.SecurityWebFilterChain"
  @order "org.springframework.core.annotation.Order"
  @http_method "org.springframework.http.HttpMethod"

  @registries [
    @authorize <> "AuthorizationManagerRequestMatcherRegistry",
    @expression <> "ExpressionInterceptUrlRegistry",
    @server <> "$AuthorizeExchangeSpec"
  ]
  @authorized [
    @authorize <> "AuthorizedUrl",
    @expression <> "AuthorizedUrl",
    @expression <> "MvcMatchersAuthorizedUrl",
    @server <> "$AuthorizeExchangeSpec$Access"
  ]
  @builders [@http_security, @server]

  @path_matchers ~w(requestMatchers antMatchers mvcMatchers pathMatchers)
  @computed_matchers ~w(regexMatchers matchers)
  @any_matchers ~w(anyRequest anyExchange)
  @builder_matchers ~w(securityMatcher antMatcher mvcMatcher regexMatcher requestMatcher)

  @access %{
    "permitAll" => "permit_all",
    "denyAll" => "deny_all",
    "authenticated" => "authenticated",
    "anonymous" => "anonymous",
    "fullyAuthenticated" => "fully_authenticated",
    "rememberMe" => "remember_me",
    "hasRole" => "has_role",
    "hasAnyRole" => "has_any_role",
    "hasAuthority" => "has_authority",
    "hasAnyAuthority" => "has_any_authority",
    "hasIpAddress" => "has_ip_address",
    "access" => "custom"
  }

  @typedoc "A link to make: `{\"security\", operation id, options of `SdmapSdk.Aspect.intercepts/3`}`."
  @type target :: {String.t(), SdmapSpec.Id.t(), keyword()}

  @typedoc "What the analysis finds."
  @type result :: %{targets: [target()], diagnostics: [Diagnostic.t()]}

  # A matcher: patterns as {HTTP method or nil, pattern}, every request,
  # one that the code computes, or one that never meets a plain request
  # (such as dispatcherTypeMatchers).
  @typep matcher :: {:patterns, [{String.t() | nil, String.t()}]} | :any | :computed | :none

  @doc """
  The rules that guard the `served` endpoints (see
  `SdmapSpring.WebAspects.served/0`), from the artifact's `classes`; `read`
  gives a class's bytes.
  """
  @spec analyze(Java.t(), [Element.t()], WebAspects.reader(), [WebAspects.served()]) ::
          result()
  def analyze(java, classes, read, served) do
    reactive? = WebAspects.reactive?(java)
    code = code(java, classes, read)
    {chains, chain_warnings} = chains(java, classes, code, reactive?)
    {ignored, ignored_warnings} = ignored(java, classes, code)

    chains =
      cond do
        chains != [] ->
          chains

        WebAspects.boot?(java, classes) and "spring-security-web" in WebAspects.libraries(java) ->
          [default_chain()]

        true ->
          []
      end

    targets =
      if chains == [],
        do: [],
        else: targets(served, chains, ignored)

    diagnostics =
      (chain_warnings ++ ignored_warnings)
      |> Enum.uniq()
      |> Enum.sort_by(&{&1.location["element"], &1.message})

    %{targets: Enum.sort_by(targets, &{elem(&1, 1), &1}), diagnostics: diagnostics}
  end

  ## The code

  # The calls of the methods of the classes that configure security, by
  # method key, in bytecode order.
  defp code(java, classes, read) do
    targets = targets()

    for class <- classes,
        Enum.any?(Java.methods(java, class), &configures?(java, &1)),
        {:ok, bytes} <- [read.(class)],
        {:ok, parsed} <- [ClassFile.parse(bytes, addresses: targets)],
        m <- parsed.methods,
        into: %{},
        do: {"#{class.key}##{m.name}#{m.descriptor}", m.addresses}
  end

  defp targets do
    chain =
      for(o <- @builders, n <- @builder_matchers, do: {o, n}) ++
        for n <- @path_matchers ++ @computed_matchers, do: {@matcher_configurer, n}

    rules =
      for o <- @registries, n <- @path_matchers ++ @computed_matchers ++ @any_matchers, do: {o, n}

    extra = for o <- @registries, do: {o, "dispatcherTypeMatchers"}
    access = for o <- @authorized, n <- ["not" | Map.keys(@access)], do: {o, n}
    ignored = for n <- @path_matchers ++ @computed_matchers, do: {@ignored, n}
    Enum.sort(chain ++ rules ++ extra ++ access ++ ignored)
  end

  defp configures?(java, method) do
    returns = method.attributes["returns"]

    (Beans.bean_method?(java, method) and returns in [@chain, @web_chain, @customizer]) or
      Java.method_name(method) == "configure"
  end

  # The calls of a method and of the lambdas it creates, in order.
  defp sites(java, code, method, seen \\ []) do
    if method.key in seen or length(seen) > 8 do
      []
    else
      seen = [method.key | seen]
      own = Map.get(code, method.key, [])
      own ++ Enum.flat_map(lambdas(java, method), &sites(java, code, &1, seen))
    end
  end

  defp lambdas(java, method) do
    nodes =
      case method.attributes["control_flow"] do
        %{"nodes" => nodes} when is_list(nodes) -> nodes
        _ -> []
      end

    for %{"kind" => "call", "lambda" => true, "method" => key} <- nodes,
        [class_key | _] = String.split(key, "#", parts: 2),
        %{} = class <- [java.classes[class_key]],
        target = Enum.find(Java.methods(java, class), &(&1.key == key)),
        target != nil,
        uniq: true,
        do: target
  end

  ## Chains

  defp chains(java, classes, code, reactive?) do
    returns = if reactive?, do: @web_chain, else: @chain

    found =
      for class <- classes,
          method <- chain_methods(java, class, returns),
          do: chain(java, class, method, sites(java, code, method))

    multiple? = length(found) > 1
    orders = Enum.frequencies_by(found, & &1.order)

    chains =
      found
      |> Enum.map(fn c ->
        %{c | name: if(multiple?, do: c.name), tied?: orders[c.order] > 1}
      end)
      |> Enum.sort_by(&{&1.order == nil, &1.order, &1.key})

    {chains, Enum.flat_map(found, & &1.warnings)}
  end

  defp chain_methods(java, class, returns) do
    beans =
      Enum.filter(Java.methods(java, class), fn m ->
        Beans.bean_method?(java, m) and m.attributes["returns"] == returns
      end)

    adapter =
      if returns == @chain and @adapter in WebAspects.supertypes(java, class),
        do: Enum.filter(Java.methods(java, class), &configure?(&1, @http_security)),
        else: []

    beans ++ adapter
  end

  defp configure?(method, parameter) do
    Java.method_name(method) == "configure" and
      String.ends_with?(Java.signature(method), "(L#{String.replace(parameter, ".", "/")};)V")
  end

  defp chain(java, class, method, sites) do
    adapter? = Java.method_name(method) == "configure"
    order = order(java, if(adapter?, do: class, else: method))

    {matchers, rules, computed?} = read_chain(sites)

    warnings =
      if computed? or Enum.any?(rules, &(&1.matcher == :computed)) or matchers == :computed,
        do: [unresolved(class, method)],
        else: []

    %{
      key: method.key,
      name: if(adapter?, do: class.key, else: Java.method_name(method)),
      order: order,
      tied?: false,
      default?: false,
      matcher: matchers,
      rules: rules,
      warnings: warnings
    }
  end

  defp default_chain do
    %{
      key: "",
      name: nil,
      order: nil,
      tied?: false,
      default?: true,
      matcher: :any,
      rules: [%{matcher: :any, settings: %{"access" => "authenticated"}}],
      warnings: []
    }
  end

  defp order(java, element) do
    case Java.find(java, Java.annotations(element), @order) do
      [a | _] -> a |> Java.values("value") |> Enum.find(&is_integer/1)
      [] -> nil
    end
  end

  # The chain's matcher, its rules in order, and whether a chain matcher
  # is computed.
  defp read_chain(sites) do
    state = %{chain: [], chain_computed?: false, pending: nil, negated?: false, rules: []}
    state = Enum.reduce(sites, state, &read_site/2)

    matcher =
      cond do
        state.chain_computed? -> :computed
        state.chain == [] -> :any
        true -> {:patterns, state.chain}
      end

    {matcher, Enum.reverse(state.rules), state.chain_computed?}
  end

  defp read_site(%{call: {owner, name, descriptor}} = site, state) do
    cond do
      chain_matcher?(owner, name) ->
        read_chain_matcher(site, name, descriptor, state)

      owner in @registries ->
        %{state | pending: rule_matcher(site, name, descriptor), negated?: false}

      owner in @authorized ->
        read_access(site, name, state)

      true ->
        state
    end
  end

  defp read_chain_matcher(site, name, descriptor, state) do
    case matcher(site, name, descriptor) do
      {:patterns, p} -> %{state | chain: state.chain ++ p}
      _ -> %{state | chain_computed?: true}
    end
  end

  defp read_access(_site, "not", state), do: %{state | negated?: true}
  defp read_access(_site, _name, %{pending: nil} = state), do: state

  defp read_access(site, name, state) do
    rule = %{matcher: state.pending, settings: access(site, name, state.negated?)}
    %{state | pending: nil, negated?: false, rules: [rule | state.rules]}
  end

  defp chain_matcher?(owner, name),
    do:
      (owner in @builders and name in @builder_matchers) or
        (owner == @matcher_configurer and name in (@path_matchers ++ @computed_matchers))

  defp rule_matcher(_site, name, _descriptor) when name in @any_matchers, do: :any
  defp rule_matcher(_site, "dispatcherTypeMatchers", _descriptor), do: :none
  defp rule_matcher(site, name, descriptor), do: matcher(site, name, descriptor)

  @spec matcher(map(), String.t(), String.t()) :: matcher()
  defp matcher(site, name, descriptor) do
    cond do
      name in @computed_matchers or name in ["regexMatcher", "requestMatcher"] ->
        :computed

      String.contains?(descriptor, "Matcher;") ->
        :computed

      true ->
        patterns(site)
    end
  end

  # The patterns of `(String…)`, `(String)` or `(HttpMethod, String…)`;
  # `(HttpMethod)` alone stands for every path.
  defp patterns(site) do
    {method, rest} =
      case {site.arguments, site.details} do
        {[[{:field, {@http_method, constant, _}}] | args], [_ | details]} ->
          {constant, Enum.zip(args, details)}

        {args, details} ->
          {nil, Enum.zip(args, details)}
      end

    texts =
      Enum.flat_map(rest, fn
        {_, {:array, values}} -> Enum.map(values, &text/1)
        {value, _} -> [text(value)]
      end)

    cond do
      Enum.any?(texts, &is_nil/1) -> :computed
      texts == [] and method != nil -> {:patterns, [{method, "/**"}]}
      texts == [] -> :computed
      true -> {:patterns, Enum.map(texts, &{method, &1})}
    end
  end

  defp text([{:text, t}]), do: t
  defp text(_value), do: nil

  defp access(site, name, negated?) do
    access = @access[name]

    values =
      case {site.arguments, site.details} do
        {_, [{:array, values}]} -> Enum.map(values, &text/1)
        {[value], _} -> [text(value)]
        _ -> []
      end

    values = Enum.reject(values, &is_nil/1)

    settings =
      case access do
        a when a in ~w(has_role has_any_role) -> %{"roles" => values}
        a when a in ~w(has_authority has_any_authority) -> %{"authorities" => values}
        a when a in ~w(custom has_ip_address) -> %{"rule" => List.first(values)}
        _ -> %{}
      end

    if negated?,
      do: %{"access" => "custom", "rule" => "not().#{name}(#{Enum.join(values, ", ")})"},
      else: Map.put(settings, "access", access)
  end

  ## Ignored paths

  defp ignored(java, classes, code) do
    found =
      for class <- classes,
          method <- Java.methods(java, class),
          ignoring?(java, class, method),
          do: {class, method, read_ignored(sites(java, code, method))}

    patterns = for {_, _, {ps, _}} <- found, p <- ps, do: p
    warnings = for {class, method, {_, true}} <- found, do: unresolved(class, method)
    {patterns, warnings}
  end

  defp ignoring?(java, class, method) do
    (Beans.bean_method?(java, method) and method.attributes["returns"] == @customizer) or
      (@adapter in WebAspects.supertypes(java, class) and
         configure?(method, @web <> "builders.WebSecurity"))
  end

  defp read_ignored(sites) do
    Enum.reduce(sites, {[], false}, fn
      %{call: {@ignored, name, descriptor}} = site, {acc, computed?} ->
        case matcher(site, name, descriptor) do
          {:patterns, p} -> {acc ++ p, computed?}
          _ -> {acc, true}
        end

      _site, acc ->
        acc
    end)
  end

  ## Matching

  # The links for the endpoints that a rule guards.
  defp targets(served, chains, ignored) do
    chains = Enum.map(chains, &prepare_chain/1)
    ignored = prepare({:patterns, ignored})
    endpoints = Enum.map(served, &{&1, address(&1)})

    matchers = [ignored | Enum.flat_map(chains, &[&1.matcher | matchers(&1.rules)])]
    lists = for {:patterns, patterns, _methods} <- matchers, do: patterns
    meeting = PathPatterns.meeting(lists, Enum.map(endpoints, &elem(&1, 1)))

    for {s, address} <- endpoints, t <- target(s, address, chains, ignored, meeting), do: t
  end

  defp address(s), do: Contract.http_address(operation_method(s.operation), s.path)

  defp matchers(rules), do: for({_place, rule} <- rules, do: rule.matcher)

  # A chain with its rules by place, and with the places of the rules of
  # each pattern (`by_pattern`) and of those without patterns (`always`).
  defp prepare_chain(chain) do
    rules =
      for {rule, place} <- Enum.with_index(chain.rules),
          into: %{},
          do: {place, %{rule | matcher: prepare(rule.matcher)}}

    by_pattern =
      for {place, %{matcher: {:patterns, patterns, _}}} <- rules,
          address <- Map.keys(patterns),
          do: {address, place}

    Map.merge(chain, %{
      matcher: prepare(chain.matcher),
      rules: rules,
      by_pattern: Enum.group_by(by_pattern, &elem(&1, 0), &elem(&1, 1)),
      always: for({place, %{matcher: matcher}} when is_atom(matcher) <- rules, do: place)
    })
  end

  # A matcher whose patterns are looked up by address, with the HTTP
  # method of each pattern as written.
  defp prepare({:patterns, list}) do
    methods = for {method, p} <- Enum.reverse(list), method != nil, into: %{}, do: {p, method}
    {:patterns, PathPatterns.new(for {m, p} <- list, do: {rule_address(m, p), p}), methods}
  end

  defp prepare(matcher), do: matcher

  # The link for one endpoint, if a rule guards it.
  defp target(s, address, chains, ignored, meeting) do
    case fits(ignored, address, meeting) do
      :covers ->
        []

      ignored_fit ->
        {chosen, earlier, uncertain?} = choose(steps(chains, address, meeting))

        ignored =
          if ignored_fit == :meets, do: [ignored_candidate(ignored, address, meeting)], else: []

        case chosen do
          nil ->
            []

          step ->
            candidates = ignored ++ Enum.map(earlier, &candidate(&1, address, meeting))
            [link(s, step, uncertain? or candidates != [], candidates)]
        end
    end
  end

  # The rules that meet the address, in Spring's order, as
  # {chain, rule, written pattern, decides?, uncertain?}, up to the
  # first chain that surely takes the request.
  defp steps(chains, address, meeting) do
    Enum.reduce_while(chains, [], &chain_steps(&1, address, meeting, &2))
  end

  defp chain_steps(chain, address, meeting, acc) do
    case chain_fit(chain.matcher, address, meeting) do
      nil ->
        {:cont, acc}

      fit ->
        surely? = fit == :covers and not chain.tied?
        acc = acc ++ rule_steps(chain, address, meeting, surely?)
        if surely?, do: {:halt, acc}, else: {:cont, acc}
    end
  end

  defp chain_fit(:any, _address, _meeting), do: :covers
  defp chain_fit(:computed, _address, _meeting), do: :meets
  defp chain_fit(matcher, address, meeting), do: fits(matcher, address, meeting)

  # The rules without patterns and those with a pattern that meets the
  # address: the others say nothing about it.
  defp rule_steps(chain, address, meeting, surely?) do
    met = Enum.flat_map(meeting.patterns[address] || [], &(chain.by_pattern[&1] || []))
    rules = (chain.always ++ met) |> Enum.uniq() |> Enum.sort() |> Enum.map(&chain.rules[&1])

    {steps, _} =
      Enum.flat_map_reduce(rules, false, fn rule, tainted? ->
        case {rule.matcher, rule_fit(rule.matcher, address, meeting)} do
          {:computed, _} ->
            {[], true}

          {_, nil} ->
            {[], tainted?}

          {_, {fit, written}} ->
            decides? = fit == :covers and surely?
            {[{chain, rule, written, decides?, tainted? or chain.tied?}], tainted?}
        end
      end)

    steps
  end

  defp rule_fit(:any, _address, _meeting), do: {:covers, nil}
  defp rule_fit(:none, _address, _meeting), do: nil
  defp rule_fit(:computed, _address, _meeting), do: nil

  defp rule_fit({:patterns, patterns, _}, address, meeting),
    do: PathPatterns.fit(patterns, address, meeting)

  # The first rule that decides, else the first that meets the address;
  # with the other rules that may apply instead, and whether it is
  # uncertain itself.
  defp choose([]), do: {nil, [], false}

  defp choose(steps) do
    case Enum.find_index(steps, &elem(&1, 3)) do
      nil ->
        [first | rest] = steps
        {first, rest, true}

      i ->
        {earlier, [step | _]} = Enum.split(steps, i)
        {step, earlier, elem(step, 4)}
    end
  end

  # A rule that may apply instead of the chosen one, for the setting
  # `candidates`.
  # A rule for every request names the pattern of its chain.
  defp candidate({chain, rule, written, _decides?, _uncertain?}, address, meeting) do
    pattern =
      case {written, chain.matcher} do
        {nil, {:patterns, _, _} = m} -> elem(rule_fit(m, address, meeting), 1)
        _ -> written
      end

    rule.settings
    |> Map.merge(%{
      "pattern" => pattern,
      "method" => rule_method(rule.matcher, written),
      "chain" => chain.name
    })
    |> compact()
  end

  defp ignored_candidate(ignored, address, meeting) do
    {_, written} = rule_fit(ignored, address, meeting)
    %{"access" => "ignored", "pattern" => written}
  end

  defp fits(matcher, address, meeting) do
    with {fit, _} <- rule_fit(matcher, address, meeting), do: fit
  end

  defp rule_address(method, pattern), do: Contract.http_address(method || "ANY", pattern)

  defp operation_method(operation), do: get_in(operation.attributes, ["http", "method"]) || "ANY"

  defp link(s, {chain, rule, written, _decides?, _uncertain?}, heuristic, candidates) do
    method = rule_method(rule.matcher, written)

    settings =
      rule.settings
      |> Map.merge(%{"method" => method, "chain" => chain.name})
      |> Map.put("default", chain.default? || nil)
      |> compact()

    # In Spring's order: not sorted.
    settings =
      if candidates == [], do: settings, else: Map.put(settings, "candidates", candidates)

    {"security", s.operation.id,
     [
       phase: "before",
       mechanism: "pipeline",
       binding: if(written, do: "pattern", else: "global"),
       side: "in",
       stage: "transport",
       pattern: written,
       order: chain.order,
       heuristic: heuristic,
       settings: %{"security" => settings}
     ]}
  end

  defp rule_method({:patterns, _patterns, methods}, written), do: methods[written]
  defp rule_method(_matcher, _written), do: nil

  defp compact(map) do
    for {k, v} <- map, v != nil, v != [], into: %{} do
      {k, if(is_list(v), do: v |> Enum.uniq() |> Enum.sort(), else: v)}
    end
  end

  defp unresolved(class, method) do
    Diagnostic.warning(
      :unresolved_pattern,
      "#{class.key}: #{Java.method_name(method)} has a request matcher that the code computes; " <>
        "the rules after it are heuristic",
      %{"source" => class.source, "item" => "artifact", "element" => class.id}
    )
  end
end

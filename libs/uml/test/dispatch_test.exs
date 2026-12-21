# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapUml.DispatchTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias SdmapSdk.{Element, Link}
  alias SdmapUml.Dispatch

  defp class(key, attributes \\ %{}, parent \\ nil) do
    name = key |> String.split(~r/[.$]/) |> List.last()
    Element.new("unit", "s", key, name: name, attributes: attributes, parent: parent)
  end

  defp method(class, name, attributes \\ %{}) do
    Element.new("function", "s", class.key <> "#" <> name <> "()V",
      name: name <> "()",
      parent: class.id,
      attributes: attributes
    )
  end

  # An interface Notifier.send() with Mail and Sms implementing it, an
  # abstract Base with send() that Night extends without its own, an
  # anonymous class that is no bean, and a lambda; Mail and Sms are beans.
  defp map do
    notifier = class("x.Notifier", %{"kind" => "interface"})
    implementing = %{"interfaces" => ["x.Notifier"]}
    mail = class("x.Mail", implementing)
    sms = class("x.Sms", implementing)
    base = class("x.Base", Map.put(implementing, "access", ["public", "abstract"]))
    night = class("x.Night", %{"super" => "x.Base"})
    anon = class("x.Svc$1", implementing)
    svc = class("x.Svc", %{"fields" => [%{"name" => "notifier", "type" => "x.Notifier"}]})

    send = method(notifier, "send", %{"access" => ["public", "abstract"]})
    impls = for c <- [mail, sms, base, anon], do: method(c, "send")
    lambda = method(svc, "lambda$run$0", %{"access" => ["private", "synthetic"]})

    run =
      method(svc, "run", %{
        "control_flow" => %{
          "nodes" => [
            %{"kind" => "read", "class" => "x.Svc", "field" => "notifier", "line" => 5},
            call_node()
          ]
        }
      })

    components =
      for c <- [mail, sms],
          do: Element.new("component", "s", "bean:" <> c.key, name: c.name <> "Bean")

    represents =
      for {b, c} <- Enum.zip(components, [mail, sms]), do: Link.new("represents", b.id, c.id)

    elements =
      [notifier, mail, sms, base, night, anon, svc, send, lambda, run | impls] ++ components

    %{
      elements: elements,
      links: represents,
      implementations: %{send.id => impls ++ [lambda]},
      send: send,
      run: run,
      svc: svc,
      notifier: notifier
    }
  end

  defp call_node,
    do: %{"kind" => "call", "method" => "x.Notifier#send()V", "dispatch" => true, "line" => 5}

  defp targets(m, links \\ [], node \\ call_node()) do
    index = Dispatch.index(m.elements, m.links ++ links, m.implementations)

    for {class, method} <- Dispatch.targets(index, m.send, node, m.run),
        do: {class && class.key, method.key}
  end

  test "each class that may have objects runs its own method or the nearest inherited one" do
    assert targets(map()) == [
             {"x.Mail", "x.Mail#send()V"},
             {"x.Night", "x.Base#send()V"},
             {"x.Sms", "x.Sms#send()V"},
             {nil, "x.Svc#lambda$run$0()V"},
             {"x.Svc$1", "x.Svc$1#send()V"}
           ]
  end

  test "a field that gets beans injected narrows the classes to beans, without lambdas" do
    m = map()
    injects = Link.new("injects", m.svc.id, m.notifier.id)

    assert targets(m, [injects]) == [
             {"x.Mail", "x.Mail#send()V"},
             {"x.Sms", "x.Sms#send()V"}
           ]

    # Not on a field of the caller's class: nothing to narrow by.
    unfed = %{call_node() | "line" => 6}
    assert length(targets(m, [injects], unfed)) == 5
  end

  test "a receiver narrows the classes to those below it, without lambdas" do
    received = Map.put(call_node(), "receiver", "x.Base")
    assert targets(map(), [], received) == [{"x.Night", "x.Base#send()V"}]
  end

  test "the type arguments of the field narrow the classes" do
    converter = class("x.Conv", %{"kind" => "interface"})

    to_int =
      class("x.ToInt", %{"interfaces" => ["x.Conv"], "generic_interfaces" => ["x.Conv<x.S, x.I>"]})

    to_str =
      class("x.ToStr", %{"interfaces" => ["x.Conv"], "generic_interfaces" => ["x.Conv<x.I, x.S>"]})

    open =
      class("x.Any", %{"interfaces" => ["x.Conv"], "generic_interfaces" => ["x.Conv<T, x.I>"]})

    user =
      class("x.User", %{
        "fields" => [%{"name" => "c", "type" => "x.Conv", "generic_type" => "x.Conv<x.S, x.I>"}]
      })

    convert = method(converter, "convert", %{"access" => ["public", "abstract"]})
    impls = for c <- [to_int, to_str, open], do: method(c, "convert")
    call = %{"kind" => "call", "method" => convert.key, "dispatch" => true, "line" => 3}
    read = %{"kind" => "read", "class" => "x.User", "field" => "c", "line" => 3}
    caller = method(user, "go", %{"control_flow" => %{"nodes" => [read, call]}})

    index =
      Dispatch.index(
        [converter, to_int, to_str, open, user, convert, caller | impls],
        [],
        %{convert.id => impls}
      )

    assert for({c, _} <- Dispatch.targets(index, convert, call, caller), do: c.key) ==
             ["x.Any", "x.ToInt"]
  end

  test "a call on a lambda that the caller creates itself runs that lambda" do
    m = map()

    created = %{
      "kind" => "call",
      "lambda" => true,
      "method" => "x.Svc#lambda$run$0()V",
      "line" => 4
    }

    call = %{call_node() | "line" => 6}
    run = %{m.run | attributes: %{"control_flow" => %{"nodes" => [created, call]}}}
    index = Dispatch.index(m.elements, m.links, m.implementations)

    assert [{nil, %{key: "x.Svc#lambda$run$0()V"}}] = Dispatch.targets(index, m.send, call, run)

    # The same call on a field: the lambda is no target of its own.
    read = %{"kind" => "read", "class" => "x.Svc", "field" => "notifier", "line" => 6}
    fed = %{m.run | attributes: %{"control_flow" => %{"nodes" => [created, read, call]}}}
    injects = Link.new("injects", m.svc.id, m.notifier.id)
    index = Dispatch.index(m.elements, [injects | m.links], m.implementations)
    assert length(Dispatch.targets(index, m.send, call, fed)) == 2
  end

  test "in a lambda's body, the field read where the lambda is created narrows the call" do
    m = map()

    svc = %{
      m.svc
      | attributes: %{
          "fields" => [
            %{
              "name" => "all",
              "type" => "java.util.Map",
              "generic_type" => "java.util.Map<java.lang.String, x.Notifier>"
            }
          ]
        }
    }

    # Optional.ofNullable(all.get(key)).map(n -> n.send()) in run(), line 4.
    creator =
      method(svc, "pick", %{
        "control_flow" => %{
          "nodes" => [
            %{"kind" => "read", "class" => "x.Svc", "field" => "all", "line" => 4},
            %{"kind" => "call", "method" => "java.util.Map#get()V", "line" => 4},
            %{
              "kind" => "call",
              "lambda" => true,
              "method" => "x.Svc#lambda$pick$0()V",
              "line" => 4
            }
          ]
        }
      })

    body =
      method(svc, "lambda$pick$0", %{
        "access" => ["private", "synthetic"],
        "control_flow" => %{"nodes" => [call_node()]}
      })

    elements = [svc, creator, body | Enum.reject(m.elements, &(&1.id == svc.id))]
    injects = Link.new("injects", svc.id, m.notifier.id)
    index = Dispatch.index(elements, [injects | m.links], m.implementations)

    assert for({c, _} <- Dispatch.targets(index, m.send, call_node(), body), do: c.key) ==
             ["x.Mail", "x.Sms"]

    # Without the injection, the field holds any Notifier, the lambda too.
    index = Dispatch.index(elements, m.links, m.implementations)
    assert length(Dispatch.targets(index, m.send, call_node(), body)) == 5
  end

  test "a field read before an earlier decision on the line does not feed the call" do
    m = map()
    read = %{"kind" => "read", "class" => "x.Svc", "field" => "notifier", "line" => 5}
    decision = %{"kind" => "decision", "line" => 5}
    run = %{m.run | attributes: %{"control_flow" => %{"nodes" => [read, decision, call_node()]}}}
    injects = Link.new("injects", m.svc.id, m.notifier.id)
    index = Dispatch.index(m.elements, [injects | m.links], m.implementations)
    assert length(Dispatch.targets(index, m.send, call_node(), run)) == 5
  end

  test "of equal calls on one line, only the one after the field read is made on it" do
    m = map()
    read = %{"kind" => "read", "class" => "x.Svc", "field" => "notifier", "line" => 5}
    decision = %{"kind" => "decision", "line" => 5}
    nodes = [read, call_node(), decision, call_node()]
    run = %{m.run | attributes: %{"control_flow" => %{"nodes" => nodes}}}
    injects = Link.new("injects", m.svc.id, m.notifier.id)
    index = Dispatch.index(m.elements, [injects | m.links], m.implementations)

    assert length(Dispatch.targets(index, m.send, call_node(), run, 1)) == 2
    assert length(Dispatch.targets(index, m.send, call_node(), run, 3)) == 5
  end

  test "an implements link makes a class a subtype where its attributes do not say so" do
    api = class("x.Api", %{"kind" => "interface"})
    impl = class("x.Impl")
    run = method(api, "run", %{"access" => ["public", "abstract"]})
    impl_run = method(impl, "run")
    links = [Link.new("implements", impl_run.id, run.id)]
    index = Dispatch.index([api, impl, run, impl_run], links, %{run.id => [impl_run]})
    call = %{"kind" => "call", "method" => run.key, "dispatch" => true}

    assert [{%{key: "x.Impl"}, %{key: "x.Impl#run()V"}}] = Dispatch.targets(index, run, call, nil)
  end

  test "a call that the map knows no code for has no targets" do
    m = map()
    index = Dispatch.index(m.elements, [], %{})
    assert Dispatch.targets(index, m.send, call_node(), m.run) == []
  end

  test "a nested class is named after the classes it is in" do
    outer = class("x.Outer")
    inner = class("x.Outer$Inner", %{}, outer.id)
    index = Dispatch.index([outer, inner], [], %{})
    assert Dispatch.class_name(index, inner) == "Outer.Inner"
    assert Dispatch.class_name(index, outer) == "Outer"
  end

  # Report.render() calls header() on `this` (and on another Report, a
  # parameter); AuditReport extends Report and overrides header().
  defp report_map do
    report = class("x.Report")
    audit = class("x.AuditReport", %{"super" => "x.Report"})
    header = method(report, "header")
    audit_header = method(audit, "header")
    call = %{"kind" => "call", "method" => header.key, "dispatch" => true}

    render =
      method(report, "render", %{
        "control_flow" => %{"nodes" => [Map.put(call, "this", true), call]}
      })

    elements = [report, audit, header, audit_header, render]
    index = Dispatch.index(elements, [], %{header.id => [header, audit_header]})
    %{index: index, header: header, render: render, call: call, audit: audit}
  end

  test "a call on this runs the method of the object's class" do
    r = report_map()
    on_this = Map.put(r.call, "this", true)

    keys = fn node, this ->
      for {c, m} <- Dispatch.targets(r.index, r.header, node, r.render, nil, this),
          do: {c.key, m.key}
    end

    both = [{"x.AuditReport", "x.AuditReport#header()V"}, {"x.Report", "x.Report#header()V"}]
    assert keys.(on_this, nil) == both
    assert keys.(on_this, r.audit) == [{"x.AuditReport", "x.AuditReport#header()V"}]
    # A call on another object of the class may reach both.
    assert keys.(r.call, r.audit) == both
  end

  test "a method that inherits into a class with other targets has a variant for it" do
    r = report_map()
    assert Dispatch.variants(r.index) == %{r.render.id => [r.audit]}
  end

  property "the targets do not depend on the order of elements and links" do
    m = map()
    injects = Link.new("injects", m.svc.id, m.notifier.id)
    expected = targets(m, [injects])

    check all(
            elements <- shuffled(m.elements),
            links <- shuffled([injects | m.links])
          ) do
      index = Dispatch.index(elements, links, m.implementations)

      assert for(
               {c, x} <- Dispatch.targets(index, m.send, call_node(), m.run),
               do: {c.key, x.key}
             ) ==
               expected
    end
  end

  # The list in an order that StreamData chooses (and shrinks).
  defp shuffled(list) do
    StreamData.integer()
    |> StreamData.list_of(length: length(list))
    |> StreamData.map(fn keys ->
      list |> Enum.zip(keys) |> Enum.sort_by(&elem(&1, 1)) |> Enum.map(&elem(&1, 0))
    end)
  end
end

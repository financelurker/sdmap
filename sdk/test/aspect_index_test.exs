# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: Apache-2.0

defmodule SdmSdk.Aspect.IndexTest do
  use ExUnit.Case, async: true

  alias SdmSdk.{Aspect, Element, Link}
  alias SdmSdk.Aspect.Index

  # An artifact with a package org.shop.service: the beans OrderService
  # and PaymentService (each represented by a Spring component) and the
  # helper MoneyUtil; a sub-package with one more bean; an advice method
  # in an aspect class elsewhere; an operation that OrderService exposes.
  defp fixture do
    artifact = Element.new("artifact", "s", "app")
    pkg = Element.new("package", "s", "org.shop.service", parent: artifact.id)
    sub = Element.new("package", "s", "org.shop.service.internal", parent: pkg.id)
    aop = Element.new("package", "s", "org.shop.aop", parent: artifact.id)

    class = fn package, name -> Element.new("class", "s", name, parent: package.id) end
    method = fn c, name -> Element.new("method", "s", c.key <> "#" <> name, parent: c.id) end

    order = class.(pkg, "org.shop.service.OrderService")
    payment = class.(pkg, "org.shop.service.PaymentService")
    money = class.(pkg, "org.shop.service.MoneyUtil")
    audit = class.(sub, "org.shop.service.internal.AuditService")
    aspect = class.(aop, "org.shop.aop.LogAspect")

    methods = %{
      place: method.(order, "place()V"),
      pay: method.(payment, "pay()V"),
      round: method.(money, "round()V"),
      audit: method.(audit, "audit()V"),
      time: method.(aspect, "time()V")
    }

    beans =
      for c <- [order, payment, audit],
          do: Element.new("component", "s", c.key, attributes: %{"framework" => "spring"})

    other = Element.new("component", "s", money.key, attributes: %{"framework" => "other"})
    operation = Element.new("operation", "s", "POST /orders")

    elements =
      [artifact, pkg, sub, aop, order, payment, money, audit, aspect, operation, other] ++
        beans ++ Map.values(methods)

    represents =
      for {b, c} <- Enum.zip(beans ++ [other], [order, payment, audit, money]),
          do: Link.new("represents", b.id, c.id)

    %{
      by_id: Map.new(elements, &{&1.id, &1}),
      represents: represents,
      pkg: pkg,
      order: order,
      operation: operation,
      m: methods
    }
  end

  @spring %{"represented_by" => %{"framework" => "spring"}}

  defp link(f, to, opts \\ []),
    do: Aspect.intercepts(f.m.time.id, to, [phase: "around", mechanism: "proxy"] ++ opts)

  test "a link to a package without scope stands for every method below it" do
    f = fixture()
    l = link(f, f.pkg.id, binding: "pattern")
    index = Index.new(f.by_id, [l | f.represents])

    assert Index.places(index, l) ==
             Enum.sort(for k <- [:place, :pay, :round, :audit], do: f.m[k].id)
  end

  test "a scope narrows a package link to the classes that matching components represent" do
    f = fixture()
    l = link(f, f.pkg.id, binding: "pattern", scope: @spring)
    assert l.attributes["scope"] == @spring
    index = Index.new(f.by_id, [l | f.represents])

    # Forward: the beans, the one in the sub-package too; not MoneyUtil.
    assert Index.places(index, l) == Enum.sort(for k <- [:place, :pay, :audit], do: f.m[k].id)

    # Backward: the same answer from each method.
    assert Index.interceptors(index, f.m.place.id) == [l]
    assert Index.interceptors(index, f.m.audit.id) == [l]
    assert Index.interceptors(index, f.m.round.id) == []
    assert Index.interceptors(index, f.m.time.id) == []
  end

  test "every attribute of represented_by must match" do
    f = fixture()
    scope = %{"represented_by" => %{"framework" => "spring", "kind" => "service"}}
    l = link(f, f.pkg.id, scope: scope)
    index = Index.new(f.by_id, [l | f.represents])
    assert Index.places(index, l) == []
  end

  test "links to methods, classes and contracts; backward links sorted" do
    f = fixture()
    to_class = link(f, f.order.id, binding: "annotation")
    to_method = Aspect.intercepts(f.m.pay.id, f.m.place.id, phase: "before")

    to_contract =
      Aspect.intercepts(f.m.time.id, f.operation.id, phase: "before", side: "in")

    links = [to_contract, to_method, to_class | f.represents]
    index = Index.new(f.by_id, links)

    assert Index.places(index, to_class) == [f.m.place.id]
    assert Index.places(index, to_contract) == [f.operation.id]
    assert Index.interceptors(index, f.operation.id) == [to_contract]

    assert Index.interceptors(index, f.m.place.id) ==
             Enum.sort_by([to_class, to_method], &Link.sort_key/1)
  end

  test "the order of the links does not change the result" do
    f = fixture()
    links = [link(f, f.pkg.id, scope: @spring), link(f, f.order.id) | f.represents]
    expected = Index.new(f.by_id, links)
    ids = Map.keys(f.by_id)

    # Every rotation of the links, and each reversed.
    orders =
      for i <- 0..(length(links) - 1),
          rotated = Enum.drop(links, i) ++ Enum.take(links, i),
          order <- [rotated, Enum.reverse(rotated)],
          do: order

    for order <- orders do
      index = Index.new(f.by_id, order)

      for id <- ids do
        assert Index.interceptors(index, id) == Index.interceptors(expected, id)
      end
    end
  end
end

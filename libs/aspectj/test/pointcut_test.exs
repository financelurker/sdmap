# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapAspectJ.PointcutTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias SdmapAspectJ.Pointcut

  doctest SdmapAspectJ.Pointcut

  @service "com.shop.order.OrderService"
  @api "com.shop.order.OrderApi"

  defp jp(overrides \\ %{}) do
    Map.merge(
      %{
        class: @service,
        supertypes: [@service, @api, "java.lang.Object"],
        method: "place",
        parameters: ["java.lang.String", "int"],
        returns: "com.shop.order.Order",
        modifiers: ["public"],
        annotations: ["com.shop.audit.Audited"],
        class_annotations: ["org.springframework.stereotype.Service"],
        bean: "orderService"
      },
      overrides
    )
  end

  defp m(text, jp \\ jp(), opts \\ []) do
    {:ok, p} = Pointcut.parse(text)
    Pointcut.match(p, jp, opts)
  end

  describe "execution" do
    test "return type, declaring type, name and parameters" do
      assert m("execution(* com.shop..*(..))") == :yes
      assert m("execution(* com.shop..*.*(..))") == :yes
      assert m("execution(* com.shop.*.*(..))") == :no
      assert m("execution(* com.shop.order.*Service.place*(..))") == :yes
      assert m("execution(com.shop.order.Order place(String, int))") == :yes
      assert m("execution(* place(String, ..))") == :yes
      assert m("execution(* place(.., int))") == :yes
      assert m("execution(* place(*, *))") == :yes
      assert m("execution(* place(*))") == :no
      assert m("execution(* place())") == :no
      assert m("execution(void place(..))") == :no
      assert m("execution(* com.other..*(..))") == :no
    end

    test "modifiers, annotations and throws" do
      assert m("execution(public * *(..))") == :yes
      assert m("execution(!public * *(..))") == :no
      assert m("execution(@com.shop.audit.Audited * *(..))") == :yes
      assert m("execution(@com.shop.audit.Other * *(..))") == :no
      assert m("execution(* place(..) throws java.io.IOException)") == :yes
    end

    test "a declaring super-type may declare the method: maybe; + takes sub-types" do
      assert m("execution(* com.shop.order.OrderApi.*(..))") == :maybe
      assert m("execution(* com.shop.order.OrderApi+.*(..))") == :yes
      assert m("execution(* java.util.List.*(..))") == :no
    end

    test "simple names resolve to java.lang, primitives and the aspect's package" do
      assert m("execution(Order place(..))", jp(), package: "com.shop.order") == :yes
      assert m("execution(Order place(..))") == :no

      arrays = jp(%{parameters: ["java.lang.String[]"]})
      assert m("execution(* *(String[]))", arrays) == :yes
      assert m("execution(* *(String...))", arrays) == :yes
      assert m("execution(* *(String))", arrays) == :no

      assert m("execution(* *(java.util.List<String>))", jp(%{parameters: ["java.util.List"]})) ==
               :yes
    end
  end

  describe "other designators" do
    test "within, @annotation, @within, bean" do
      assert m("within(com.shop..*)") == :yes
      assert m("within(com.shop.order.OrderApi+)") == :yes
      assert m("within(com.other..*)") == :no
      assert m("@annotation(com.shop.audit.Audited)") == :yes
      assert m("@within(org.springframework.stereotype.Service)") == :yes
      assert m("@within(org.springframework.stereotype.Repository)") == :no
      assert m("bean(*Service)") == :yes
      assert m("bean(order*)") == :yes
      assert m("bean(*Repository)") == :no
      assert m("bean(*)", jp(%{bean: nil})) == :no
    end

    test "a bound parameter stands for its type" do
      bindings = %{"audited" => "com.shop.audit.Audited", "id" => "java.lang.String"}
      assert m("@annotation(audited)", jp(), bindings: bindings) == :yes
      assert m("args(id, ..)", jp(), bindings: bindings) == :maybe
    end

    test "run-time designators are checked by declared types: maybe or no" do
      assert m("this(com.shop.order.OrderApi)") == :maybe
      assert m("target(com.shop.order.OrderService)") == :maybe
      assert m("target(java.util.List)") == :no
      assert m("args(String, int)") == :maybe
      assert m("args(int)") == :no
      assert m("@target(org.springframework.stereotype.Service)") == :maybe
      assert m("@args(com.x.Valid, ..)") == :maybe
      assert m("@args(com.x.Valid)") == :no
    end

    test "what cannot be decided is unresolved, unless the rest rules it out" do
      assert m("cflow(execution(* *(..)))") == {:unresolved, "cflow"}
      assert m("call(* *(..))") == {:unresolved, "call"}
      assert m("if()") == {:unresolved, "if"}
      assert m("within(com.other..*) && cflow(execution(* *(..)))") == :no
      assert m("within(com.shop..*) || cflow(execution(* *(..)))") == :yes
      assert m("!cflow(execution(* *(..)))") == {:unresolved, "cflow"}
    end
  end

  describe "combinations" do
    test "&&, ||, ! and their word forms, with precedence" do
      assert m("within(com.shop..*) && !bean(*Service)") == :no
      assert m("within(com.shop..*) and not bean(*Repository)") == :yes
      assert m("bean(x) || bean(y) && within(com..*)") == :no
      assert m("bean(*Service) or bean(y) and within(nope..*)") == :yes
      assert m("(bean(*Service) || bean(y)) && within(nope..*)") == :no
      assert m("within(com.shop..*) && args(String, ..)") == :maybe
    end

    test "named pointcuts resolve through the caller, with their own bindings" do
      {:ok, service} = Pointcut.parse("within(com.shop..*Service)")
      {:ok, audited} = Pointcut.parse("@annotation(a)")
      {:ok, loop} = Pointcut.parse("com.shop.Pointcuts.loop()")

      resolve = fn
        "com.shop.Pointcuts.service", 0 -> {:ok, service, %{}, "com.shop"}
        "audited", 1 -> {:ok, audited, %{"a" => "com.shop.audit.Audited"}, "com.shop"}
        "com.shop.Pointcuts.loop", 0 -> {:ok, loop, %{}, "com.shop"}
        _, _ -> :error
      end

      opts = [resolve: resolve]
      assert m("com.shop.Pointcuts.service() && audited(x)", jp(), opts) == :yes
      assert m("com.shop.Pointcuts.service() && !audited(x)", jp(), opts) == :no
      assert m("missing()", jp(), opts) == {:unresolved, "unknown pointcut missing"}

      assert m("com.shop.Pointcuts.loop()", jp(), opts) ==
               {:unresolved, "cycle via com.shop.Pointcuts.loop"}
    end
  end

  describe "parse errors" do
    test "report what is wrong" do
      assert Pointcut.parse("") == {:error, "unexpected end of the expression"}
      assert Pointcut.parse("within(a..*") == {:error, "missing )"}
      assert Pointcut.parse("within") == {:error, "expected ( after within"}

      assert Pointcut.parse("within(a) bean(b)") ==
               {:error, "unexpected text after the expression"}

      assert Pointcut.parse("within(a) && ;") == {:error, "unexpected character \";\""}
      assert Pointcut.parse("within(a, b)") == {:error, "within takes one type"}
      assert {:error, "cannot read" <> _} = Pointcut.parse("execution(place(..))")
      assert {:error, "missing parameters" <> _} = Pointcut.parse("execution(* place)")
      assert Pointcut.parse("a.*(x)") == {:error, "unknown designator a.*"}
    end

    test "limits length and depth" do
      long = "bean(" <> String.duplicate("x", 5000) <> ")"
      assert Pointcut.parse(long) == {:error, "longer than 4096 bytes"}

      deep = String.duplicate("(", 40) <> "bean(x)" <> String.duplicate(")", 40)
      assert Pointcut.parse(deep) == {:error, "nested deeper than 32 levels"}

      nots = String.duplicate("!", 40) <> "bean(x)"
      assert Pointcut.parse(nots) == {:error, "nested deeper than 32 levels"}

      assert Pointcut.parse(<<0xFF>>) == {:error, "not valid UTF-8"}
    end
  end

  ## Properties

  defp leaf do
    StreamData.one_of([
      StreamData.member_of([
        "within(com.shop..*)",
        "bean(*Service)",
        "@annotation(com.x.A)",
        "args(String, ..)",
        "execution(public * com.shop..*Service.find*(String, ..))",
        "execution(* *(..))",
        "this(com.x.B+)",
        "cflow(x)",
        "service()",
        "com.shop.P.audited(a)"
      ])
    ])
    |> StreamData.map(fn text ->
      {:ok, p} = Pointcut.parse(text)
      p
    end)
  end

  defp tree do
    StreamData.tree(leaf(), fn child ->
      StreamData.one_of([
        StreamData.map(child, &{:not, &1}),
        StreamData.map({child, child}, fn {a, b} -> {:and, a, b} end),
        StreamData.map({child, child}, fn {a, b} -> {:or, a, b} end)
      ])
    end)
  end

  defp depth({:not, a}), do: 1 + depth(a)
  defp depth({op, a, b}) when op in [:and, :or], do: 1 + max(depth(a), depth(b))
  defp depth(_), do: 0

  property "print/1 writes what parse/1 reads back" do
    check all(p <- tree(), depth(p) < 16) do
      assert Pointcut.parse(Pointcut.print(p)) == {:ok, p}
    end
  end

  property "the order of super-types and annotations does not change a match" do
    check all(p <- tree(), depth(p) < 16, seed <- StreamData.integer()) do
      :rand.seed(:exsss, {seed, seed, seed})
      j = jp()

      shuffled = %{
        j
        | supertypes: Enum.shuffle(j.supertypes),
          annotations: Enum.shuffle(j.annotations ++ ["com.x.A"]),
          class_annotations: Enum.shuffle(j.class_annotations)
      }

      ordered = %{j | annotations: j.annotations ++ ["com.x.A"]}
      assert Pointcut.match(p, shuffled) == Pointcut.match(p, ordered)
    end
  end
end

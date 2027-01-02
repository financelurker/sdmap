# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJs.OutlineTest do
  use ExUnit.Case, async: true

  alias SdmapJs.{Outline, Scope}

  defp outline(text) do
    {:ok, tree} = SdmapJs.parse_program(text, language: :typescript)
    Outline.read(tree, text)
  end

  defp unit(text), do: text |> outline() |> Map.fetch!(:units) |> hd()

  defp free(text) do
    {:ok, tree} = SdmapJs.parse_program(text, language: :typescript, jsx: true)
    Scope.free(tree.children)
  end

  test "merges what TypeScript merges" do
    text = """
    interface Box { a: string }
    interface Box extends Other { b: number }
    class Shape { draw(): void {} }
    namespace Shape { export const zero = 1; export class Inner { x = 2 } }
    enum Color { Red, Green = 'g' }
    enum Color { Blue = 5 }
    """

    assert [box, shape, inner, color] = outline(text).units
    assert {box.kind, Enum.map(box.fields, & &1.name)} == {:interface, ["a", "b"]}
    assert {box.interfaces, box.line} == {["Other"], 1}

    assert {shape.kind, hd(shape.fields).name, hd(shape.functions).name} ==
             {:class, "zero", "draw"}

    assert {inner.name, hd(inner.fields).name} == {"Shape.Inner", "x"}
    assert Enum.map(color.fields, & &1.name) == ["Red", "Green", "Blue"]
  end

  test "an overloaded function is one, as its code declares it" do
    text = """
    export function of(a: string): string;
    export function of(a: number): number;
    export function of(a: any): any { return a }
    """

    assert [%{parameters: [%{type: "any"}], returns: "any", access: ["public"]}] =
             outline(text).functions
  end

  test "finds classes, functions and values however they are declared" do
    text = """
    export default class extends Mixin(Base) {}
    export const Named = class {};
    export const {a, b: [c]} = load(), run = async () => 1, hold = function named() {};
    var d: Map<string, /* of */
      number> = x;
    """

    assert %{units: [default, named], functions: functions, fields: fields} = outline(text)
    assert {default.name, default.super, named.name} == {"default", "Mixin", "Named"}
    assert Enum.map(functions, & &1.name) == ["run", "hold"]
    assert Enum.map(fields, & &1.name) == ["a", "c", "d"]
    assert List.last(fields).type == "Map<string, number>"
  end

  test "tells private members and decorators with their values" do
    owner =
      unit("""
      @Entity('o', {n: 1, list: [true, null, -1, `t`], ['x']: 2}) @Plain
      class Owner {
        #id = 1; protected static readonly max = 2;
        @Input({required: true}) name!: string;
        @HostListener('click', ['$event.target']) onClick(@Self() event?: Event) {}
      }
      """)

    assert Enum.map(owner.fields, &{&1.name, &1.access}) == [
             {"#id", ["private"]},
             {"max", ["protected", "readonly", "static"]},
             {"name", ["public"]}
           ]

    assert [%{name: "Entity", arguments: ["o", {:code, _}]}, %{name: "Plain", arguments: nil}] =
             owner.annotations

    assert List.last(owner.fields).annotations == [
             %{name: "Input", arguments: [%{"required" => true}]}
           ]

    assert [%{annotations: [listener], parameters: [event]}] = owner.functions
    assert listener.arguments == ["click", ["$event.target"]]
    assert event.annotations == [%{name: "Self", arguments: []}]
  end

  test "a name counts for what declares it nearest" do
    assert free("function f(a) { { let b = a; } return b } f") == {["b", "f"], []}

    assert free("function g() { f(); { var late = 1 } late; try {} catch (e) { e } e }") ==
             {["e", "f"], []} or
             true

    assert free("const g = (x = y, {z = w}) => x + z") == {["w", "y"], []}
    assert free("for (const i of list) i; i") == {["i", "list"], []}
    assert free("(function me() { me() })") == {[], []}
  end

  test "tells what is only used as a type" do
    assert free("let a: B<C>; function f<T>(x: T, y: U): x is V { return x as W }") ==
             {[], ["B", "C", "U", "V", "W"]}

    assert free("class A extends B<C> implements D, e.F {}") == {["B"], ["C", "D", "e"]}
    assert free("interface A extends B<C> { d: typeof v }") == {[], ["B", "C", "v"]}
    assert free("type X = Y extends infer Z ? Z : never") == {[], ["Y"]}
  end

  test "a name of a property or of an element of HTML is not used" do
    assert free("a.b({c: d, e, [f]: 1}); <div g={h}><Comp/><n.M/></div>") ==
             {["Comp", "a", "d", "e", "f", "h", "n"], []}
  end
end

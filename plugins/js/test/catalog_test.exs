# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJsAnalyzer.CatalogTest do
  # One test for each construct that the catalog has as evaluated, or for
  # several that only occur together. SdmapTools.Catalog checks that none is
  # missing.
  use ExUnit.Case, async: true

  import SdmapJsAnalyzer.CodeHelper

  # An application whose start is `main`, with more files if they are needed.
  defp app(main, files \\ %{}, npm \\ %{}) do
    npm = Map.merge(%{"kind" => "application", "main" => ["main.ts"]}, npm)
    analyze(input(%{"app" => Map.put(files, "main.ts", main)}, [artifact("app", npm)]))
  end

  defp unit(main, name), do: element(app(main), "main.ts::" <> name).attributes
  defp function(main, name), do: element(app(main), "main.ts" <> name).attributes
  defp module(main), do: element(app(main), "main.ts").attributes

  # What the start uses of the file `a.ts`.
  defp uses(main, a \\ "export class A {}; export default class {}; export const b = 1"),
    do:
      for(
        {{"main.ts", to}, how} <- references(app(main, %{"a.ts" => a})),
        into: %{},
        do: {to, how}
      )

  describe "declarations" do
    @tag catalog: [
           {"typescript/syntax", ~w(ClassDeclaration)},
           {"typescript/keyword", ~w(abstract)},
           {"typescript/literal", ~w(Identifier)}
         ]
    test "class" do
      assert %{"kind" => "class", "access" => ["abstract"]} = unit("abstract class Ä_$ {}", "Ä_$")
    end

    @tag catalog: [{"typescript/syntax", ~w(ClassExpression)}]
    test "class as a value" do
      assert %{"kind" => "class"} = unit("const A = class B {}", "A")
    end

    @tag catalog: [{"typescript/syntax", ~w(HeritageClause ExpressionWithTypeArguments)}]
    test "heirs" do
      text = "class A extends mix(B)<C> implements D, E<F> {} class B {}"
      assert %{"super" => "mix", "interfaces" => ["D", "E"]} = unit(text, "A")
      assert %{"super" => "main.ts::B"} = unit("class A extends B {} class B {}", "A")
    end

    @tag catalog: [{"typescript/syntax", ~w(InterfaceDeclaration)}]
    test "interface" do
      assert %{"kind" => "interface", "fields" => [%{"name" => "b", "type" => "number"}]} =
               unit("interface A { b: number }", "A")
    end

    @tag catalog: [{"typescript/syntax", ~w(TypeAliasDeclaration)}]
    test "type" do
      assert %{"kind" => "type", "fields" => [%{"name" => "b"}]} = unit("type A = {b: 1}", "A")
    end

    @tag catalog: [
           {"typescript/syntax", ~w(EnumDeclaration EnumMember)},
           {"language/rule", ["Constant enums"]}
         ]
    test "enum" do
      for text <- ["enum A { B, 'c d' = 1 << 2 }", "const enum A { B, 'c d' = 4 }"] do
        assert %{"kind" => "enum", "fields" => fields} = unit(text, "A")
        assert Enum.map(fields, & &1["name"]) == ["B", "c d"]
      end
    end

    @tag catalog: [
           {"typescript/syntax", ~w(ModuleDeclaration ModuleBlock)},
           {"typescript/keyword", ~w(namespace module)}
         ]
    test "namespace" do
      for word <- ["namespace", "module"] do
        text = "#{word} A.B { export class C {} function d() {} }"
        assert %{"kind" => "namespace"} = unit(text, "A.B")
        assert %{"kind" => "class"} = unit(text, "A.B.C")
        assert %{"kind" => "function"} = function(text, "::A.B#d")
      end
    end

    @tag catalog: [{"typescript/syntax", ~w(FunctionDeclaration Parameter)}]
    test "function with its parameters" do
      assert %{"parameters" => ["string", "?", "number[]"], "parameter_names" => ~w(a b c)} =
               function("function f(a: string, b = 1, ...c: number[]) {}", "#f")
    end

    @tag catalog: [{"language/rule", ["Overloads"]}]
    test "overloads are one function" do
      text = "function f(a: string): void; function f(a: any) {}"
      assert keys(app(text), "function") == ["main.ts#f"]
      assert %{"parameters" => ["any"]} = function(text, "#f")
    end

    @tag catalog: [{"language/rule", ["Merged declarations"]}]
    test "declarations of one name are one" do
      text = "interface A { b: 1 } class A { c = 2 } namespace A { export const d = 3 }"
      assert %{"kind" => "class", "fields" => fields} = unit(text, "A")
      assert fields |> Enum.map(& &1["name"]) |> Enum.sort() == ~w(b c d)
    end

    @tag catalog: [{"language/rule", ["Missing semicolon"]}]
    test "a missing semicolon" do
      text = "let a = 1\nlet b = a\n++a\nfunction f() { return\n1 }\nclass C { d\n e }"
      assert keys(app(text), "function") == ["main.ts#f"]
      assert Enum.map(module(text)["fields"], & &1["name"]) == ~w(a b)
      assert Enum.map(unit(text, "C")["fields"], & &1["name"]) == ~w(d e)
    end
  end

  describe "members" do
    @tag catalog: [{"typescript/syntax", ~w(Constructor)}]
    test "constructor, whose parameters may be fields" do
      text = "class A { constructor(private b: string, c: number) {} }"

      assert %{"kind" => "constructor", "parameters" => ~w(string number)} =
               function(text, "::A#constructor")

      assert [%{"name" => "b", "access" => ["private"]}] = unit(text, "A")["fields"]
    end

    @tag catalog: [
           {"typescript/syntax", ~w(MethodDeclaration)},
           {"typescript/keyword", ~w(public protected private static)},
           {"typescript/literal", ~w(PrivateIdentifier)}
         ]
    test "methods and who may call them" do
      text =
        "class A { b() {} public c() {} protected d() {} private e() {} #f() {} static g() {} }"

      for {name, access} <- [
            {"b", ["public"]},
            {"c", ["public"]},
            {"d", ["protected"]},
            {"e", ["private"]},
            {"#f", ["private"]},
            {"g(static)", ["public", "static"]}
          ],
          do: assert(%{"access" => ^access} = function(text, "::A#" <> name))
    end

    @tag catalog: [
           {"typescript/syntax", ~w(PropertyDeclaration)},
           {"typescript/keyword", ~w(readonly)}
         ]
    test "fields" do
      assert [%{"name" => "b", "type" => "B", "access" => ["public", "readonly"]}] =
               unit("class A { readonly b: B = c }", "A")["fields"]
    end

    @tag catalog: [{"typescript/syntax", ~w(Decorator)}]
    test "decorators at a class and at its members" do
      text = "@D({a: 1}) class A { @E() b; @F('x') c() {} d(@G e) {} }"
      assert [%{"type" => "D", "values" => %{"a" => 1}}] = unit(text, "A")["annotations"]
      assert [%{"annotations" => [%{"type" => "E"}]}] = unit(text, "A")["fields"]

      assert [%{"type" => "F", "values" => %{"0" => "x"}}] =
               function(text, "::A#c")["annotations"]

      assert [[%{"type" => "G"}]] = function(text, "::A#d")["parameter_annotations"]
    end
  end

  describe "imports" do
    @tag catalog: [
           {"typescript/syntax", ~w(ImportDeclaration ImportClause NamedImports ImportSpecifier)},
           {"typescript/keyword", ~w(import)}
         ]
    test "by name and by default" do
      assert uses("import D, {A as X, type b} from './a'; new X(new D())") ==
               %{"a.ts::A" => %{}, "a.ts::default" => %{}}

      assert uses("import './a'") == %{"a.ts" => %{}}

      assert uses("import type {A} from './a'; let x: A") == %{
               "a.ts::A" => %{"type_only" => true}
             }

      assert uses("import('./a')") == %{"a.ts" => %{"loads" => "lazy"}}
    end

    @tag catalog: [{"typescript/syntax", ~w(NamespaceImport)}]
    test "of a whole file" do
      assert uses("import * as a from './a'; a.b") == %{"a.ts" => %{}}
    end

    @tag catalog: [
           {"typescript/syntax", ~w(ImportEqualsDeclaration ExternalModuleReference)},
           {"typescript/keyword", ~w(require)}
         ]
    test "of the old form" do
      assert uses("import a = require('./a'); a.b") == %{"a.ts" => %{}}
      assert uses("const a = require('./a')") == %{"a.ts" => %{}}
    end

    @tag catalog: [
           {"typescript/syntax", ~w(ImportAttributes ImportAttribute)},
           {"typescript/keyword", ~w(assert)}
         ]
    test "with attributes" do
      for word <- ["with", "assert"] do
        assert uses("import {b} from './a' #{word} {type: 'x', 'y': 'z'}; b") == %{"a.ts" => %{}}
      end
    end
  end

  describe "exports" do
    @tag catalog: [
           {"typescript/syntax",
            ~w(ExportDeclaration NamedExports ExportSpecifier NamespaceExport)},
           {"typescript/keyword", ~w(export)}
         ]
    test "that hand on what another file declares" do
      files = %{
        "b.ts" => "export class B {} export class C {} class D {} export {D as E}",
        "a.ts" => "export * from './b'; export {C as X} from './b'; export * as all from './b'"
      }

      found = references(app("import {B, X, E, all} from './a'; B; X; E; all", files))

      for to <- ["b.ts::B", "b.ts::C", "b.ts::D", "b.ts"],
          do: assert(found[{"main.ts", to}] == %{})

      assert %{"access" => ["public"]} = unit("export class A {}", "A")
    end

    @tag catalog: [
           {"typescript/syntax", ~w(ExportAssignment)},
           {"typescript/keyword", ~w(default)}
         ]
    test "of one value" do
      assert uses("import A from './a'; A", "class B {} export default B") == %{"a.ts::B" => %{}}
      assert uses("import A = require('./a'); A", "class B {} export = B") == %{"a.ts" => %{}}
      assert %{"kind" => "function"} = function("export default function () {}", "#default")
    end
  end

  describe "settings" do
    defp config(options, more \\ %{}),
      do: JSON.encode!(Map.merge(%{"compilerOptions" => options}, more))

    # The files that the start gets to.
    defp reached(main, files, npm \\ %{"tsconfig" => "tsconfig.json"}),
      do: keys(app(main, files, npm), "unit") -- ["main.ts"]

    @tag catalog: [
           {"language/rule", ["Paths of tsconfig.json"]},
           {"tsconfig.json/compilerOptions", ~w(paths baseUrl)},
           {"tsconfig.json", ~w(extends)},
           {"angular.json/application", ~w(tsConfig)}
         ]
    test "paths and baseUrl, also of a file that is extended" do
      files = %{
        "src/a.ts" => "",
        "src/b.ts" => "",
        "base.json" => config(%{"baseUrl" => "src"}),
        "tsconfig.json" => config(%{"paths" => %{"@x" => ["a"]}}, %{"extends" => "./base"})
      }

      assert reached("import '@x'; import 'b'", files) == ["src/a.ts", "src/b.ts"]
    end

    @tag catalog: [{"tsconfig.json/compilerOptions", ~w(rootDirs)}]
    test "rootDirs" do
      files = %{
        "made/b.ts" => "",
        "src/a.ts" => "import './b'",
        "tsconfig.json" => config(%{"rootDirs" => ["src", "./made"]})
      }

      assert reached("import './src/a'", files) == ["made/b.ts", "src/a.ts"]
    end

    @tag catalog: [{"tsconfig.json/compilerOptions", ~w(moduleSuffixes)}]
    test "moduleSuffixes" do
      files = %{
        "a.ts" => "",
        "a.web.ts" => "",
        "b.ts" => "",
        "tsconfig.json" => config(%{"moduleSuffixes" => [".web", ""]})
      }

      assert reached("import './a'; import './b'", files) == ["a.web.ts", "b.ts"]
    end

    @tag catalog: [{"tsconfig.json/compilerOptions", ~w(customConditions)}]
    test "customConditions" do
      exports = %{"default" => "./built.js", "source" => "./ui.ts"}

      found = fn options ->
        input(
          %{
            "app" => %{"tsconfig.json" => config(options)},
            "app/web" => %{"main.ts" => "import 'ui'"},
            "app/ui" => %{
              "ui/package.json" => JSON.encode!(%{"name" => "ui", "exports" => exports}),
              "ui/ui.ts" => "",
              "ui/built.js" => ""
            }
          },
          [
            artifact("app/web", %{
              "kind" => "application",
              "main" => ["main.ts"],
              "tsconfig" => "tsconfig.json"
            }),
            artifact("app/ui", %{
              "kind" => "library",
              "root" => "ui",
              "package" => "ui/package.json",
              "main" => ["none.ts"]
            })
          ]
        )
        |> analyze()
        |> references()
        |> Map.keys()
      end

      assert found.(%{}) == [{"main.ts", "built.js"}]
      assert found.(%{"customConditions" => ["source"]}) == [{"main.ts", "ui.ts"}]
    end

    @tag catalog: [
           {"tsconfig.json/compilerOptions",
            ~w(verbatimModuleSyntax importsNotUsedAsValues preserveValueImports)}
         ]
    test "an import without a use" do
      how = fn options ->
        files = %{"a.ts" => "export const a = 1", "tsconfig.json" => config(options)}
        found = app("import {a} from './a'", files, %{"tsconfig" => "tsconfig.json"})
        references(found)[{"main.ts", "a.ts"}]
      end

      assert how.(%{"verbatimModuleSyntax" => false}) == %{"type_only" => true}
      assert how.(%{"importsNotUsedAsValues" => "remove"}) == %{"type_only" => true}
      assert how.(%{"verbatimModuleSyntax" => true}) == %{}
      assert how.(%{"importsNotUsedAsValues" => "error"}) == %{}
      assert how.(%{"preserveValueImports" => true}) == %{}
    end

    @tag catalog: [
           {"package.json", ["exports, imports, main, module, types"]},
           {"language/rule", ["exports of package.json"]}
         ]
    test "the imports of a package.json" do
      imports = %{"#a" => "./src/a.ts", "#b/*" => %{"default" => "./src/b/*.ts"}, "#c" => "rxjs"}

      files = %{
        "package.json" => JSON.encode!(%{"imports" => imports}),
        "src/a.ts" => "",
        "src/b/c.ts" => "import '#c'; import '#none'"
      }

      npm = %{"package" => "package.json"}
      found = app("import '#a'; import '#b/c'", files, npm)
      assert keys(found, "unit") == ["main.ts", "src/a.ts", "src/b/c.ts"]
      [%{attributes: %{"diagnostics" => gaps}}] = found.enrichments

      assert for(%{"code" => "unresolved_import"} = g <- gaps, do: g["detail"]) ==
               ["no file found for the import #none"]

      assert [%{message: message}] = found.diagnostics
      assert message =~ ": rxjs"
    end
  end

  describe "what the map leaves out" do
    defp gaps(main, files \\ %{}) do
      for %{attributes: %{"diagnostics" => gaps}} <- app(main, files).enrichments,
          %{"code" => "not_evaluated"} = gap <- gaps,
          do: {gap["detail"], gap["path"], gap["line"]}
    end

    test "is told once for each construct, with its first place" do
      files = %{"a.ts" => "\nif (a) fetch('b')\nexport let a = 1"}
      found = gaps("import {a} from './a'\nif (a) if (a) a", files)
      assert {"IfStatement: Branch (3 times, first here)", "a.ts", 2} in found

      assert {"fetch: HTTP request without HttpClient, or part of its address (once, here)",
              "a.ts", 2} in found
    end

    test "of packages in the catalog, and not of what the file declares itself" do
      text = """
      import {of as make, Observable} from 'rxjs';
      import {brandNew} from '@angular/core';
      import {of} from 'other';
      make(1); brandNew(of); function f(fetch) { fetch() }
      let a: Observable<Promise<1>>;
      """

      found = for {text, _, 4} <- gaps(text), do: text
      assert "of of rxjs: Stream of fixed values, empty or as an error (once, here)" in found
      assert "brandNew of @angular/core: not in the catalog (once, here)" in found
      refute Enum.any?(found, &(&1 =~ ~r/^fetch|other/))
      assert Enum.any?(gaps(text), &match?({"Observable of rxjs: " <> _, "main.ts", 5}, &1))
    end

    test "has each name of syntax in the catalog" do
      path = Path.expand("../priv/catalog/typescript.tsv", __DIR__)

      known =
        for line <- path |> File.read!() |> String.split("\n"),
            [area, name | _] <- [String.split(line, "\t")],
            into: MapSet.new(),
            do: {area, name}

      for extension <- ~w(ts tsx) do
        text =
          File.read!(Path.expand("../../../libs/js/test/fixtures/language.#{extension}", __DIR__))

        {:ok, tree} =
          SdmapJs.parse_program(text, language: :typescript, jsx: extension == "tsx")

        counted = SdmapJs.Constructs.count(tree, SdmapJs.Module.read(tree))

        for {{"typescript/" <> _, _} = construct, _} <- counted,
            do: assert(construct in known, inspect(construct))
      end
    end
  end
end

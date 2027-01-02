# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJsAnalyzer.CodeTest do
  use ExUnit.Case, async: true

  alias SdmapJsAnalyzer.Code
  alias SdmapSdk.Analyzer.{Input, SnapshotSource}
  alias SdmapSdk.{Element, Link}

  @app %{
    "src/main.ts" => """
    import './setup';
    import {Owner, Service as Api} from './app';
    import type {Id} from './app/id';
    import {unused} from './app/unused';
    const api = new Api();
    export const load = () => import('./app/lazy');
    function start(id: Id): Owner { return api.get(id); }
    """,
    "src/setup.ts" => "new Worker(new URL('./app/worker', import.meta.url));",
    "src/app/index.ts" =>
      "export * from './owner'; export {OwnerService as Service} from './service';",
    "src/app/owner.ts" => """
    import {Entity} from '@shop/model';
    export interface Named { name: string }
    export class Owner extends Base implements Named, Entity {
      static count = 0;
      get name(): string { return ''; }
      set name(to) {}
      static of(from: {name: string}): Owner[] { return []; }
      private check = (deep = true) => deep;
    }
    @Plain abstract class Base { constructor(protected readonly id: number) {} }
    """,
    "src/app/service.ts" => """
    import {Inject, Injectable} from '@angular/core';
    import * as rx from 'rxjs';
    import {Owner} from './owner';
    import {URL_TOKEN} from './token';
    @Injectable({providedIn: 'root', useFactory: () => 1})
    export class OwnerService {
      constructor(@Inject(URL_TOKEN) url: string) {}
      get(id): rx.Observable<Owner> { return null!; }
    }
    """,
    "src/app/token.ts" => "export const URL_TOKEN = 'url';",
    "src/app/id.ts" => "export type Id = number | 'Id';",
    "src/app/unused.ts" => "export const unused = 1;",
    "src/app/lazy.ts" => "export default class {}",
    "src/app/worker.ts" => "import {nothing} from './nothing';\nimport './style.css';",
    "src/app/owner.spec.ts" => "import {Owner} from './owner';"
  }

  defp artifact(source, npm, attributes \\ %{}),
    do: Element.new("artifact", source, "artifact", attributes: Map.put(attributes, "npm", npm))

  defp input(files, elements, links \\ []) do
    sources =
      for {id, files} <- Enum.sort(files) do
        items =
          for {key, text} <- files,
              do: %{key: key, sha256: text, size: 0, origin: key, revision: "1"}

        %SnapshotSource{id: id, type: "npm", mode: :refreshed, items: items}
      end

    read = fn source, key ->
      if text = files[source][key], do: {:ok, text}, else: {:error, :unknown_item}
    end

    %Input{sources: sources, read: read, elements: elements, links: links, options: %{}}
  end

  defp app(files \\ @app),
    do:
      input(%{"app" => %{}, "app/shop" => files}, [
        artifact("app/shop", %{
          "kind" => "application",
          "main" => ["src/main.ts"],
          "package" => "package.json"
        })
      ])

  defp analyze(input) do
    assert Code.applies?(input)
    {:ok, found} = Code.analyze(input)
    assert Enum.uniq_by(found.elements, & &1.id) == found.elements
    found
  end

  defp keys(found, type), do: for(%{type: ^type} = e <- found.elements, do: e.key) |> Enum.sort()
  defp element(found, key), do: Enum.find(found.elements, &(&1.key == key))

  defp references(found) do
    keys = Map.new(found.elements, &{&1.id, &1.key |> Path.basename()})

    for %{type: "references"} = l <- found.links,
        into: %{},
        do: {{keys[l.from], keys[l.to]}, l.attributes}
  end

  test "has the folders, files, classes and functions that the start leads to" do
    found = analyze(app())
    assert keys(found, "namespace") == ["src", "src/app"]

    assert keys(found, "unit") ==
             ~w(src/app/id.ts src/app/id.ts::Id src/app/index.ts src/app/lazy.ts
                src/app/lazy.ts::default src/app/owner.ts src/app/owner.ts::Base
                src/app/owner.ts::Named src/app/owner.ts::Owner src/app/service.ts
                src/app/service.ts::OwnerService src/app/token.ts src/app/unused.ts
                src/app/worker.ts src/main.ts src/setup.ts)

    assert keys(found, "function") ==
             ~w|src/app/owner.ts::Base#constructor src/app/owner.ts::Owner#check
                src/app/owner.ts::Owner#name(get) src/app/owner.ts::Owner#name(set)
                src/app/owner.ts::Owner#of(static) src/app/service.ts::OwnerService#constructor
                src/app/service.ts::OwnerService#get src/main.ts#load src/main.ts#start|

    by_id = Map.new(found.elements, &{&1.id, &1.key})
    parent = fn key -> by_id[element(found, key).parent] end
    assert parent.("src/app/owner.ts::Owner#check") == "src/app/owner.ts::Owner"
    assert parent.("src/app/owner.ts::Owner") == "src/app/owner.ts"
    assert parent.("src/app/owner.ts") == "src/app"
    assert element(found, "src/app").parent == hd(app().elements).id
  end

  test "writes names in full in types, heirs and decorators" do
    found = analyze(app())
    owner = element(found, "src/app/owner.ts::Owner")
    assert owner.layers == ["typescript"]

    assert owner.attributes == %{
             "kind" => "class",
             "access" => ["public"],
             "super" => "src/app/owner.ts::Base",
             "interfaces" => ["src/app/owner.ts::Named", "npm/@shop/model::Entity"],
             "fields" => [%{"name" => "count", "access" => ["public", "static"]}],
             "line" => 3
           }

    assert element(found, "src/app/owner.ts::Base").attributes["annotations"] ==
             [%{"type" => "Plain", "values" => %{}}]

    assert element(found, "src/app/owner.ts::Base").attributes["fields"] == [
             %{"name" => "id", "type" => "number", "access" => ["protected", "readonly"]}
           ]

    assert element(found, "src/app/service.ts::OwnerService").attributes["annotations"] == [
             %{
               "type" => "npm/@angular/core::Injectable",
               "values" => %{"providedIn" => "root", "useFactory" => %{"code" => "() => 1"}}
             }
           ]

    get = element(found, "src/app/service.ts::OwnerService#get").attributes
    assert get["returns"] == "npm/rxjs::Observable<src/app/owner.ts::Owner>"
    assert {get["parameters"], get["parameter_names"]} == {["?"], ["id"]}

    assert element(found, "src/app/service.ts::OwnerService#constructor").attributes[
             "parameter_annotations"
           ] == [
             [
               %{
                 "type" => "npm/@angular/core::Inject",
                 "values" => %{"0" => %{"code" => "URL_TOKEN"}}
               }
             ]
           ]

    # The name of a member and a text are no types.
    assert element(found, "src/app/owner.ts::Owner#of(static)").attributes["parameters"] ==
             ["{name: string}"]

    assert element(found, "src/app/id.ts::Id").attributes["type"] == "number | 'Id'"
  end

  test "leads from who uses a name to where it is declared" do
    type = %{"type_only" => true}

    assert references(analyze(app())) == %{
             {"main.ts", "setup.ts"} => %{},
             {"main.ts", "owner.ts::Owner"} => type,
             {"main.ts", "service.ts::OwnerService"} => %{},
             {"main.ts", "id.ts::Id"} => type,
             {"main.ts", "unused.ts"} => type,
             {"main.ts", "lazy.ts"} => %{"loads" => "lazy"},
             {"setup.ts", "worker.ts"} => %{"loads" => "worker"},
             {"index.ts", "owner.ts"} => %{},
             {"index.ts", "service.ts::OwnerService"} => %{},
             {"owner.ts::Owner", "owner.ts::Base"} => %{},
             {"owner.ts::Owner", "owner.ts::Named"} => type,
             {"service.ts::OwnerService", "owner.ts::Owner"} => type,
             {"service.ts::OwnerService", "token.ts"} => %{}
           }
  end

  test "says what it has not read" do
    found = analyze(app(Map.put(@app, "src/app/unused.ts", "export const = ;")))
    assert [%{attributes: attributes}] = found.enrichments
    assert attributes["unread"] == "incomplete"

    assert [broken, unreached, missing] = Enum.sort_by(attributes["diagnostics"], & &1["code"])
    assert {broken["path"], broken["line"]} == {"src/app/unused.ts", 1}

    assert {unreached["code"], unreached["detail"]} ==
             {"unreached_files", "src/app/owner.spec.ts"}

    assert {missing["code"], missing["detail"], missing["path"], missing["line"]} ==
             {"unresolved_import", "./nothing", "src/app/worker.ts", 1}

    assert element(found, "src/app/unused.ts").attributes["unread"] == broken["code"]
    assert [%{code: :skipped_file}, %{code: :undeclared_package}] = found.diagnostics
  end

  test "reads all files of a project without a start" do
    input =
      input(%{"lib" => %{"a.js" => "var x = function () {}", "b/c.js" => "", "b/d.html" => ""}}, [
        artifact("lib", %{"kind" => "application"})
      ])

    found = analyze(input)
    assert keys(found, "unit") == ["a.js", "b/c.js"]
    assert keys(found, "namespace") == ["(project folder)", "b"]
    assert keys(found, "function") == ["a.js#x"]
    assert element(found, "a.js").layers == ["javascript"]
    assert found.enrichments == []
  end

  test "goes from one project of a workspace into another one, and tells which packages each needs" do
    files = %{
      "app" => %{
        "package.json" => "{}",
        "shared.ts" => "export * from 'd3'; import 'undeclared'",
        "tsconfig.json" => ~s({"compilerOptions": {"paths": {"@ui": ["ui/index.ts"]}}})
      },
      "app/web" => %{
        "web/main.ts" =>
          "import {A, other} from '@ui'; import fs from 'node:fs'; import '../shared'; import 'rxjs/x'; let a: A"
      },
      "app/ui" => %{"ui/index.ts" => "export class A {} export class B extends A {}"}
    }

    workspace = artifact("app", %{"kind" => "workspace", "package" => "package.json"})

    web =
      artifact("app/web", %{
        "kind" => "application",
        "main" => ["web/main.ts"],
        "root" => "web",
        "package" => "package.json",
        "tsconfig" => "tsconfig.json"
      })

    ui =
      artifact("app/ui", %{"kind" => "library", "main" => ["ui/index.ts"], "root" => "ui"})

    library = fn name ->
      Element.new("library", "app", name,
        attributes: %{"purl" => "pkg:npm/#{String.replace(name, "@", "%40")}@1.0.0"}
      )
    end

    [rxjs, d3, unused] = libraries = Enum.map(["rxjs", "@types/d3", "x"], library)

    links =
      for l <- libraries, do: Link.new("depends_on", workspace.id, l.id, %{"scope" => "peer"})

    found = analyze(input(files, [workspace, web, ui | libraries], links))

    assert {"main.ts", "index.ts::A"} in Map.keys(references(found))
    assert element(found, "ui/index.ts").source == "app/ui"
    assert element(found, "shared.ts").source == "app"

    assert for(%{type: "depends_on"} = l <- found.links, do: {l.from, l.to, l.attributes}) ==
             [{web.id, rxjs.id, %{"scope" => "peer"}}]

    assert [%{code: :undeclared_package, location: %{"source" => "app"}, message: message}] =
             found.diagnostics

    assert message =~ ": undeclared"
    assert unused.id != d3.id
  end

  test "an export that leads in a circle stands for the file" do
    files = %{
      "src/main.ts" => "import {a, b} from './a'; a; b",
      "src/a.ts" => "export * from './b'; export {b} from './b'",
      "src/b.ts" => "export * from './a'; export {b} from './a'"
    }

    assert {"main.ts", "a.ts"} in Map.keys(references(analyze(app(files))))
  end

  test "the order of the sources and files does not matter" do
    input = app()
    turned = for s <- Enum.reverse(input.sources), do: %{s | items: Enum.reverse(s.items)}
    assert analyze(%{input | sources: turned}) == analyze(input)
  end

  test "does not apply without a project and has no options" do
    refute Code.applies?(input(%{}, [Element.new("artifact", "app", "artifact")]))
    assert Code.validate_options(%{}) == :ok
    assert {:error, [{"/x", _}]} = Code.validate_options(%{"x" => 1})
  end
end

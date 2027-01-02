# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJs.ModuleTest do
  use ExUnit.Case, async: true

  alias SdmapJs.Module

  doctest SdmapJs.Constructs
  doctest SdmapJs.Json
  doctest SdmapJs.Module
  doctest SdmapJs.Outline
  doctest SdmapJs.Resolver
  doctest SdmapJs.Scope

  defp read(text) do
    {:ok, tree} = SdmapJs.parse_program(text, language: :typescript)
    Module.read(tree)
  end

  defp imports(text), do: for(i <- read(text).imports, do: {i.how, i.source, i.names, i.type})

  test "reads each form of an import" do
    for {text, import} <- [
          {"import './a'", {:import, "./a", [], false}},
          {"import D, {b as c} from './a'",
           {:import, "./a", [{"default", "D"}, {"b", "c"}], false}},
          {"import * as n from './a'", {:import, "./a", [{"*", "n"}], false}},
          {"import n = require('./a')", {:import, "./a", [{"*", "n"}], false}},
          {"import type {T} from './a'", {:import, "./a", [{"T", "T"}], true}},
          {"import {type T} from './a'", {:import, "./a", [{"T", "T"}], true}},
          {"import {type T, b} from './a'", {:import, "./a", [{"T", "T"}, {"b", "b"}], false}},
          {"export {a as b} from './a'", {:export, "./a", [{"a", "b"}], false}},
          {"export * from './a'", {:export, "./a", [], false}},
          {"export type * as n from './a'", {:export, "./a", [{"*", "n"}], true}},
          {"const l = () => import('./a').then(m => m.A)", {:lazy, "./a", [], false}},
          {"const r = require(`./a`)", {:require, "./a", [], false}},
          {"let t: import('./a').T", {:type, "./a", [], true}},
          {"new Worker(new URL('./a', import.meta.url))", {:worker, "./a", [], false}}
        ],
        do: assert(imports(text) == [import], text)
  end

  test "does not guess a file that the code puts together" do
    assert imports("import(`./${a}`); require(a); require(); new Worker(a); new Worker()") == []
    assert imports("new Worker(new URL('./a', base)); import n = A.B") == []
  end

  test "reads each form of an export" do
    for {text, exports} <- [
          {"export class A {}", %{"A" => {:local, "A"}}},
          {"export default class A {}", %{"default" => {:local, "A"}}},
          {"export default class {}", %{"default" => {:local, "default"}}},
          {"export default () => 1", %{"default" => {:local, "default"}}},
          {"class A {} export default A", %{"default" => {:local, "A"}}},
          {"export const a = 1, {b} = c", %{"a" => {:local, "a"}, "b" => {:local, "b"}}},
          {"export interface I {}; export type T = I; export enum E {}",
           %{"I" => {:local, "I"}, "T" => {:local, "T"}, "E" => {:local, "E"}}},
          {"let a; export {a as b}", %{"b" => {:local, "a"}}},
          {"export {a as b} from './a'", %{"b" => {:from, "./a", "a"}}},
          {"export * as n from './a'", %{"n" => {:from, "./a", "*"}}},
          {"import {a as x} from './a'; export {x as y}", %{"y" => {:from, "./a", "a"}}},
          {"import D from './a'; export default D", %{"default" => {:from, "./a", "default"}}},
          {"class A {}", %{}}
        ],
        do: assert(read(text).exports == exports, text)

    assert read("export * from './a'; export * as n from './b'").stars == ["./a"]
  end
end

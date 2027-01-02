// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

// Brings the names in typescript.tsv up to the installed versions of
// TypeScript, Angular and RxJS. It decides nothing: an entry that is there
// keeps its decision, a new one gets none, and the test in tools/ fails until
// somebody fills it in. Areas without a generator below are written by hand.
//
//   npm install --ignore-scripts typescript@6.0.3 rxjs@7.8 @angular/build@22 \
//     @angular/{animations,common,compiler,core,elements,forms,localize}@22 \
//     @angular/{platform-browser,platform-browser-dynamic,platform-server}@22 \
//     @angular/{router,service-worker,ssr,upgrade}@22
//   node typescript.mjs FOLDER [FOLDER_OF_ANGULAR_15 ...]
//
// Each folder holds a node_modules. Those of older versions of Angular, the
// oldest first, say since when a name exists, and add those that are gone.

import fs from "fs";
import path from "path";
import { createRequire } from "module";
import { fileURLToPath, pathToFileURL } from "url";

const [now, ...older] = process.argv.slice(2).map((folder) => path.resolve(folder));
const file = path.join(path.dirname(fileURLToPath(import.meta.url)), "typescript.tsv");
const require = createRequire(now + "/");
const ts = require("typescript");
const { SymbolFlags: Flags, SyntaxKind: Kinds } = ts;

const found = new Map();
const generated = new Set();

function add(area, name, kind, notes = []) {
  generated.add(area);
  const key = area + "\t" + name;
  if (!found.has(key)) found.set(key, [kind, notes.filter(Boolean).join(", ")]);
}

// ---- Syntax ----

const kindNames = new Map();
for (const name of Object.keys(Kinds)) {
  if (isNaN(name) && !/^(First|Last)/.test(name) && !kindNames.has(Kinds[name])) kindNames.set(Kinds[name], name);
}

const INNER =
  /^(Bundle|SyntaxList|NotEmitted|PartiallyEmitted|CommaList|Synthetic|Count|InputFiles|Unparsed|JSDoc|SourceFile)/;

for (const [value, name] of kindNames) {
  if (value >= Kinds.FirstNode && value < Kinds.FirstJSDocNode && !INNER.test(name)) add("typescript/syntax", name, "syntax node");
}
for (let kind = Kinds.FirstPunctuation; kind <= Kinds.LastPunctuation; kind++) {
  if (ts.tokenToString(kind)) add("typescript/token", ts.tokenToString(kind), "token");
}
for (let kind = Kinds.FirstKeyword; kind <= Kinds.LastKeyword; kind++) {
  add("typescript/keyword", ts.tokenToString(kind), "keyword");
}
for (let kind = Kinds.FirstLiteralToken; kind <= Kinds.LastTemplateToken; kind++) add("typescript/literal", kindNames.get(kind), "literal");
for (const name of ["Identifier", "PrivateIdentifier", "JsxText", "JsxTextAllWhiteSpaces"]) add("typescript/literal", name, "literal");

// ---- Templates of Angular ----

const compiler = await import(pathToFileURL(now + "/node_modules/@angular/compiler/fesm2022/compiler.mjs"));
for (const name of Object.keys(compiler)) {
  if (name.startsWith("TmplAst") && name !== "TmplAstRecursiveVisitor") add("angular/template", name.slice(7), "template node");
  if (compiler[name]?.prototype instanceof compiler.AST) add("angular/expression", name, "template expression");
}

// ---- Options ----

for (const option of ts.optionDeclarations) add("tsconfig.json/compilerOptions", option.name, "option");

const build = now + "/node_modules/@angular/build/";
const { builders } = JSON.parse(fs.readFileSync(build + "builders.json"));
for (const builder of Object.keys(builders)) {
  const schema = JSON.parse(fs.readFileSync(build + builders[builder].schema));
  for (const option of Object.keys(schema.properties ?? {})) add("angular.json/" + builder, option, "build option");
}

// ---- What packages export, and the names that are always there ----

// The entries of a package, by the files of its types.
function entries(folder, name) {
  const root = path.join(folder, "node_modules", name);
  if (!fs.existsSync(root)) return [];
  const json = JSON.parse(fs.readFileSync(root + "/package.json"));
  const exported = json.exports ?? { ".": { types: json.types ?? json.typings } };
  return Object.keys(exported).flatMap((key) => {
    if (/\*|package\.json|\.s?css|schematics|^\.\/prebuilt|internal|locales|testing/.test(key)) return [];
    let types = exported[key];
    while (types && typeof types === "object") types = types.types ?? types.import ?? types.default ?? types.node ?? types.require;
    return /\.d\.[mc]?ts$/.test(types) ? [[name + key.slice(1), path.join(root, types)]] : [];
  });
}

function program(files, platform) {
  const lib = ["esnext", platform, platform + ".iterable", platform + ".asynciterable"]
    .map((name) => `lib.${name}.d.ts`)
    .filter((name) => fs.existsSync(path.join(path.dirname(require.resolve("typescript")), name)));
  return ts.createProgram(files, { target: 99, module: 99, moduleResolution: 100, skipLibCheck: true, types: [], lib });
}

// Reads the symbols of a program as [name, kind, notes].
function reader(checker) {
  const typeOf = (symbol) => checker.getTypeOfSymbol(symbol);

  const takesFunction = (type) =>
    [...type.getCallSignatures(), ...type.getConstructSignatures()].some((signature) =>
      signature.parameters.some((parameter) => {
        const given = typeOf(parameter);
        return (given.isUnion() ? given.types : [given]).some(
          (one) => one.getCallSignatures().length || (one.isClassOrInterface() && /EventListener/.test(one.symbol?.name)),
        );
      }),
    );

  const notes = (symbol, type) => [
    symbol.getJsDocTags(checker).some((tag) => tag.name === "deprecated") && "deprecated",
    type && takesFunction(type) && "takes a function",
  ];

  const kind = ({ flags }) =>
    flags & Flags.Class ? "class"
    : flags & Flags.Function ? "function"
    : flags & Flags.Enum ? "enum"
    : flags & Flags.ValueModule && !(flags & Flags.Variable) ? "module"
    : flags & Flags.Variable ? "value"
    : flags & Flags.Interface ? "interface"
    : flags & Flags.TypeAlias ? "type"
    : "value";

  const symbolName = (symbol) => symbol.name.replace(/^__@(\w+)@.*/, "[Symbol.$1]");

  const member = (owner, separator, symbol) => {
    const type = typeOf(symbol);
    return [owner + separator + symbolName(symbol), type.getCallSignatures().length ? "method" : "field", notes(symbol, type)];
  };

  const top = (name, symbol) => [name, kind(symbol), notes(symbol, symbol.flags & Flags.Value ? typeOf(symbol) : null)];

  const open = (symbol) =>
    !/^(ɵ|_|#|prototype$)/.test(symbol.name) &&
    !(symbol.declarations ?? []).some((d) => ts.getCombinedModifierFlags(d) & (ts.ModifierFlags.Private | ts.ModifierFlags.Protected));

  return { checker, typeOf, member, top, open };
}

function exported(folder, names) {
  const files = names.flatMap((name) => entries(folder, name));
  const checked = program(files.map(([, file]) => file), "dom");
  const { checker, typeOf, member, top, open } = reader(checked.getTypeChecker());
  const rows = [];
  for (const [area, file] of files) {
    const module = checker.getSymbolAtLocation(checked.getSourceFile(file));
    for (const given of module ? checker.getExportsOfModule(module) : []) {
      const { name } = given;
      if (/^[ɵ_]/.test(name)) continue;
      const symbol = given.flags & Flags.Alias ? checker.getAliasedSymbol(given) : given;
      rows.push([area, ...top(name, symbol)]);
      if (!(symbol.flags & Flags.Class)) continue;
      const own = checker.getDeclaredTypeOfSymbol(symbol).getProperties().filter((m) => open(m) || /^__@iterator/i.test(m.name));
      for (const one of own) rows.push([area, ...member(name, "#", one)]);
      for (const one of typeOf(symbol).getProperties().filter(open)) rows.push([area, ...member(name, ".", one)]);
    }
  }
  return rows;
}

// Objects with members of their own, such as `Math` and `Promise`.
const OBJECT = /Constructor$|^(Math|JSON|Reflect|Atomics|Console|Navigator|Storage|__type)$|^Crypto/;

function globals(platform) {
  const checked = program([], platform);
  const { checker, typeOf, member, top } = reader(checked.getTypeChecker());
  const rows = [];
  for (const symbol of checker.getSymbolsInScope(checked.getSourceFiles()[0], Flags.Value | Flags.Type)) {
    const files = new Set((symbol.declarations ?? []).map((d) => path.basename(d.getSourceFile().fileName)));
    const area = files.size && [...files].every((file) => /^lib\.(dom|webworker)/.test(file)) ? "lib." + platform : "lib.esnext";
    const { name } = symbol;
    rows.push([area, ...top(name, symbol)]);
    if (symbol.flags & (Flags.Interface | Flags.Class)) {
      for (const one of symbol.members?.values() ?? []) {
        if (one.flags & Flags.Value && (!one.name.startsWith("__") || one.name.startsWith("__@"))) rows.push([area, ...member(name, "#", one)]);
      }
    }
    const type = symbol.flags & Flags.Value && !(symbol.flags & Flags.Function) ? typeOf(symbol) : null;
    if (type && name !== "globalThis" && (OBJECT.test(type.symbol?.name) || symbol.valueDeclaration?.type?.members)) {
      for (const one of type.getProperties()) {
        if (one.name !== "prototype" && !one.name.startsWith("__")) rows.push([area, ...member(name, ".", one)]);
      }
    }
  }
  return rows;
}

const PACKAGES = ["rxjs", ...fs.readdirSync(now + "/node_modules/@angular").sort().map((name) => "@angular/" + name)].filter(
  (name) => !/\/(build|compiler|compiler-cli|cli)$/.test(name),
);
const major = (folder) => parseInt(JSON.parse(fs.readFileSync(folder + "/node_modules/@angular/core/package.json")).version);

const current = exported(now, PACKAGES);
const names = new Set(current.map(([, name]) => name));
const versions = new Map();
const gone = new Map();
for (const folder of older) {
  for (const row of exported(folder, PACKAGES)) {
    const key = row[0] + "\t" + row[1];
    versions.set(key, [...(versions.get(key) ?? []), major(folder)]);
    if (!names.has(row[1])) gone.set(key, row);
  }
}
// A package that the older folders lack says nothing about its names.
const compared = (area) => older.length && older.every((folder) => fs.existsSync(`${folder}/node_modules/${area.split("/", 2).join("/")}`));
for (const [area, name, kind, notes] of current) {
  const first = versions.get(area + "\t" + name)?.[0] ?? major(now);
  const since = area.startsWith("@angular") && compared(area) && first > major(older[0]) && `since Angular ${first}`;
  add(area, name, kind, [since, ...notes]);
}
for (const [key, [area, name, kind, notes]] of gone) {
  const known = versions.get(key);
  if (area.startsWith("@angular")) add(area, name, kind, [`until Angular ${known.at(-1)}`, ...notes]);
}

const inBrowser = globals("dom");
for (const row of inBrowser) add(...row);
const seen = new Set(inBrowser.map(([, name]) => name));
for (const row of globals("webworker")) if (row[0] === "lib.webworker" && !seen.has(row[1])) add(...row);

// ---- The file ----

const lines = fs.readFileSync(file, "utf8").trimEnd().split("\n");
const head = lines.filter((line) => line.startsWith("#"));
const rows = [];
for (const line of lines.filter((line) => !line.startsWith("#"))) {
  const [area, name, kind, decision, stage, meaning, note] = line.split("\t");
  const key = area + "\t" + name;
  if (!generated.has(area)) rows.push([area, name, kind, decision, stage, meaning, note]);
  else if (found.has(key)) rows.push([area, name, found.get(key)[0], decision, stage, meaning, found.get(key)[1]]);
  else continue;
  found.delete(key);
}
const added = found.size;
for (const [key, [kind, note]] of found) rows.push([...key.split("\t"), kind, "", "", "", note]);

const order = (a, b) => (a < b ? -1 : a > b ? 1 : 0);
rows.sort((a, b) => order(a[0], b[0]) || order(a[1], b[1]));
fs.writeFileSync(file, [...head, ...rows.map((row) => row.join("\t"))].join("\n") + "\n");
console.log(`${rows.length} entries, ${added} new without a decision`);

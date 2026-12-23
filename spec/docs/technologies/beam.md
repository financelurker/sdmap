<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: CC-BY-4.0
-->

# Technology `beam`

The public API of code on the BEAM, written in Erlang, Elixir or another
language that compiles to it: the functions that code in another
application can call. Concept: `call`; contract type: `operation`.

A function is part of the API if its module exports it and the compiler
did not generate it: functions whose name begins with `__` (such as
`__struct__/0` or `__protocol__/1`), `module_info/0,1` and
`behaviour_info/1` are not part of it, nor are the bodies of anonymous
functions. A macro is part of it like a function. So is each callback of
a behaviour: it has no code, but it is what the modules implementing the
behaviour offer, such as the plugin interface of a library. Whether a
function is documented (`@doc false`) is not considered, since a release
usually strips the documentation from its modules.

**Namespace:** the name of the OTP application that holds the module,
such as `sdmap_sdk`, as a Hex package names it. Two versions of an
application offer the same contract for a function they both have.

**Address:** the module, `#`, the function name, `/` and its arity, such
as `SdmapSdk.Element#new/3`. The module is written as in Elixir source
(see [Attributes of BEAM elements](../data-model.md#attributes-of-beam-elements)):
`SdmapSdk.Element` for the module `Elixir.SdmapSdk.Element`, an Erlang
module by its name, such as `lists`, and with a leading `:` if that name
begins with an upper case letter. A macro has the arity of its source,
without the argument that the compiler adds. The reference
implementation is `SdmapSpec.Contract.beam_address/3`.

The function that offers the API `exposes` its contract: a link from the
function to the operation.

**Attribute `beam`:**

| Member | Meaning |
|---|---|
| `module` | The module, written as in the address |
| `function` | The function name |
| `arity` | The arity |
| `macro` | `true` for a macro; left out otherwise |
| `callback` | `true` for a callback of a behaviour; left out otherwise |

## Exposed contracts

Like the technology [`java`](java.md#exposed-contracts), `beam` is the
API of code: a map's `beam` contracts are its exposed entry points only
if it has no `operation`, `channel` or `trigger` contracts of other
technologies.

<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: CC-BY-4.0
-->

# Technology `file`

Files and folders in a file system. Concepts:

- `configuration`, contract type `config_source`: a file or directory
  outside the artifact that the program loads its configuration from,
  such as `/etc/shop/extra.yml` or a Kubernetes secret mounted at
  `/etc/secrets/`. See
  [Requirements on the environment](../data-model.md#requirements-on-the-environment).
- `data`, contract type `dataset`: a file or a folder of files that code
  reads or writes, such as `/out/orders/` into which one system writes
  CSV files and from which another one reads them.
- `trigger`, contract type `trigger`: a file arriving in a folder, which
  starts code, such as a file inbound adapter or a watcher of the folder.

## Configuration

**Namespace:** the application that the environment serves, such as
the value of `spring.application.name`, or `null` if it is not known.

**Address:** the path as written, without a prefix such as `file:`,
`optional:` or `configtree:`, after `${…}` placeholders are resolved by
the rules for [configuration values](../data-model.md#configuration-values);
a placeholder that cannot be resolved stays as written.

**Attribute `file`:** `path`, the address; `config_tree`, `true` for a
directory with one file per key (Spring Boot's `configtree:`).

## Data and trigger

Files are shared between systems: one writes, another one reads or is
started by a file arriving. So, unlike for the configuration, the
namespace is not the application.

**Namespace:** the storage that holds the files (a file system, volume
or share), as a name, or `null` if it is not known. An analysis of the
code alone does not know it: its contracts have the namespace `null`.

**Address:** the canonical path pattern (`SdmapSpec.Pattern.file_path/1`)
of the file, or, if the file name varies, of its folder:

- `/` separates segments, also for `\` in the code; a `file:` prefix is
  removed;
- an absolute path starts with `/` or a drive letter in upper case
  (`C:/`); a relative path starts with its first segment;
- empty segments and `.` are left out, `..` stays;
- a folder ends with `/`;
- a part that the code computes at run time (a variable, an id, a date)
  is written `{}`, and adjacent ones become one;
- a glob keeps `*` (adjacent ones become one, also `**` within other
  text) and `?`; a character class `[…]` is written `?` and alternatives
  such as `{csv,txt}` are written `*`;
- a segment `**` stands for any number of segments, including none;
- a configuration placeholder `${…}` stays as written if it cannot be
  resolved by the rules for
  [configuration values](../data-model.md#configuration-values).

A path whose name is fixed is a contract of its own, such as
`/out/orders/today.csv`. Code whose file names vary uses the folder, such
as `/out/orders/` for `/out/orders/{}.csv`; its file name patterns are an
attribute. A pattern must keep at least one segment without a wildcard
(such as `/data/…` or `…/orders/{}.csv`); code whose path has none, such
as one built only from a parameter, has no contract.

**Attribute `file`:** `path`, the address; `patterns`, the file name
patterns of a folder, in the same syntax, sorted, without repeats, such
as `["{}.csv"]`. A folder without `patterns` stands for any file in it.

**Content:** a `data` contract `carries` the `data_type` of the JSON
schema that its content follows, if the configuration says which one
(see [Data types of JSON schemas](../data-model.md#data-types-of-json-schemas)).

**Wildcards:** in matching, `{}` stands for a value of at least one
character within one segment (a value in a path rarely holds a `/`; an
analyzer that knows it does writes `**`), `*` for any text within one
segment, also none, `?` for exactly one character, and `**` for any
number of segments.

**Matching:** a contract stands for the paths of `SdmapSpec.Pattern.file_paths/2`:
its address, or for a folder, the folder followed by each of its
patterns (or by `{}`). Two `data` or `trigger` contracts of `file`
[match](../data-model.md#matching-contracts) when any of their paths
overlap (`SdmapSpec.Pattern.overlap/3`):

- by `pattern`, if both paths are absolute or both are relative, and
  some path matches both, such as `/data/{}/orders/{}.csv` and
  `/data/**/orders/*.csv`; a `${…}` placeholder counts as `**` when it
  is a whole segment, and as `*` within other text;
- else by `suffix`, if both have the same segment without a wildcard at
  the same place counted from their end, other than the file name, with
  no `**` from there to the end, and their segments after it overlap one
  by one, such as `/out/orders/{}.csv` and `/in/orders/{}.csv`. Systems
  mount the same storage under different paths, so the ends of the paths
  are what they share.

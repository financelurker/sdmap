<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: AGPL-3.0-only
-->

# Changelog

All notable changes to `sdmap_java_flow` are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Added

- `SdmapJavaFlow.Classes.stored/3`: the fields that a constructor stores a
  parameter in, also through `this(…)` and `super(…)`.
- `SdmapJavaFlow.Texts`: the texts that code passes to a call, through
  branches, lambdas, results, fields, collections, interfaces and callers.
- `SdmapJavaFlow.Texts.placed/5`: what the texts of a call say, each with
  the method that decides it and the line there.
- `SdmapJavaFlow.objects/5`: the objects that a call or a method reference
  is given, of the classes that an analyzer asks for, with the types that
  the code declares where it does not create them.
- `SdmapJavaFlow`: the classes of the objects that code passes to a call or
  returns. Moved from the Spring analyzer, which used it for the events of
  `publishEvent` only, so that every analyzer of Java code can use it.
- `SdmapJavaFlow.Classes`: classes with their super types and methods.

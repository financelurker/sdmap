<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: AGPL-3.0-only
-->

# Changelog

All notable changes to `sdmap_files` are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Added

- `SdmapFiles.Tar` reads the wanted files of a TAR archive, compressed with gzip or not, within limits.
  `SdmapFiles.EntryName` says which names of entries are safe, for it and for `SdmapFiles.Zip`.

- `SdmapFiles.Zip` reads ZIP archives within limits. It was part of `sdmap_java_archive` until now, so that
  archives of other languages are read the same way.

- `SdmapFiles.media_type/1`: the media type of a resource file by its
  extension, the table the `spring` analyzer used until now, so that the
  `beam` analyzer gives the same types.

- `SdmapFiles.trigger/4`: the `trigger` element of files arriving at a
  folder, with the same address and attributes as a dataset.

- `SdmapFiles`: locations (`file:`, `classpath:`, `classpath*:`), file
  contracts and their `dataset` elements, and the resource files a
  classpath name reads, shared by the `java_io` and `spring` analyzers.
  The file contract and dataset code moved here from the `java_io`
  analyzer.

### Changed

- `SdmapFiles.resources/3` also returns whether the name tells the files surely.
- Renamed the Mix application `sdm_files` to `sdmap_files` and its modules from
  `SdmFiles` to `SdmapFiles`.

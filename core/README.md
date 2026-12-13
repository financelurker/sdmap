<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: AGPL-3.0-only
-->

# SDM core (`sdm_core`)

Builds the Software Documentation Map of a release from a snapshot and a
configuration, offline and deterministically.

Status: early development. The core runs both steps with the plugins it is
given; it knows no specific source or output format.

- **Acquire** (`SdmCore.Acquire`): connectors read the sources into a
  snapshot of content-addressed blobs and a manifest with provenance.
- **Build** (`SdmCore.Build`): analyzers turn the snapshot into the map,
  outputs render it, each filtered to its visibility level. Same snapshot,
  configuration and SDM version give byte-identical outputs.

See the module documentation of `SdmCore` and the specification in
[`spec/docs/`](../spec/docs/README.md).

## License

[AGPL-3.0-only](LICENSES/AGPL-3.0-only.txt). A commercial license is available
from the copyright holder.

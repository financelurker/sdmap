<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: CC-BY-4.0
-->

# Encoding and identifiers

## Canonical JSON

Every SDMap document, and every value an identifier is computed from, is
encoded so that equal values always give equal bytes:

- No whitespace outside strings.
- Object members sorted by key, comparing the UTF-8 bytes of the keys (the
  same as comparing code points). Duplicate keys are not allowed.
- Strings are valid UTF-8 and written as they are, except `"` and `\`, which
  are escaped with a backslash, and the control characters U+0000 to U+001F,
  which are written as `\b`, `\t`, `\n`, `\f`, `\r`, or `\u00xx` with
  lowercase hexadecimal digits.
- Numbers are integers between -(2^53 - 1) and 2^53 - 1, in decimal, without
  leading zeros, a plus sign, a fraction or an exponent.
- `true`, `false` and `null` as in JSON.

A document file contains the canonical encoding followed by one line feed.

The reference implementation is `SdmapSpec.CanonicalJson`.

## Identifiers

Identifiers are SHA-256 digests written as 64 lowercase hexadecimal digits.
They are derived from content only: never from counters, process ids, memory
references or timestamps.

- The **element id** is the digest of the canonical JSON array
  `[type, source, key]`, for example `["class","app","com.example.Foo"]`.
- The **value id** of any value is the digest of its canonical JSON. The
  snapshot of a source is identified by the value id of its entry in the
  snapshot manifest.

The reference implementation is `SdmapSpec.Id`.

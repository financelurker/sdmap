// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.tool;

import picocli.CommandLine.Option;

// Options that commands mix in.
public class CacheOptions {
    @Option(names = "--no-cache")
    boolean noCache;
}

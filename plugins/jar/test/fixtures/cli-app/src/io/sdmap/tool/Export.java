// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.tool;

import picocli.CommandLine.Command;

@Command(name = "export")
public class Export extends BaseExport {
    @Override
    Integer apply(String target) {
        return target.length();
    }
}

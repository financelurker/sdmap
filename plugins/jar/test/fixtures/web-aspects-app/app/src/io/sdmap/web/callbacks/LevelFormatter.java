// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only
package io.sdmap.web.callbacks;

import java.util.Locale;
import org.springframework.format.Formatter;

/** Reads a level from text; only addFormatters registers it. */
public class LevelFormatter implements Formatter<Level> {
    @Override
    public Level parse(String text, Locale locale) {
        return new Level();
    }

    @Override
    public String print(Level level, Locale locale) {
        return "";
    }
}

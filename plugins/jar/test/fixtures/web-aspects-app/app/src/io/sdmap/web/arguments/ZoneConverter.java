// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only
package io.sdmap.web.arguments;

import org.springframework.core.convert.converter.Converter;
import org.springframework.stereotype.Component;

/** Reads a zone from text. */
@Component
public class ZoneConverter implements Converter<String, Zone> {
    @Override
    public Zone convert(String source) {
        return new Zone();
    }
}

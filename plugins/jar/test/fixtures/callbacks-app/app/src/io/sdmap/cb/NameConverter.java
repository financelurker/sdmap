// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.cb;

import jakarta.persistence.AttributeConverter;
import jakarta.persistence.Converter;

/** Runs for the fields that name it. */
@Converter
public class NameConverter implements AttributeConverter<String, String> {
    @Override
    public String convertToDatabaseColumn(String value) {
        return String.valueOf(value);
    }

    @Override
    public String convertToEntityAttribute(String column) {
        return column;
    }
}

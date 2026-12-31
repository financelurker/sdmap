// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.cb;

import jakarta.persistence.AttributeConverter;
import jakarta.persistence.Converter;
import java.util.Locale;

/** Runs for every field of its type. */
@Converter(autoApply = true)
public class LocaleConverter implements AttributeConverter<Locale, String> {
    @Override
    public String convertToDatabaseColumn(Locale value) {
        return String.valueOf(value);
    }

    @Override
    public Locale convertToEntityAttribute(String column) {
        return Locale.forLanguageTag(column);
    }
}

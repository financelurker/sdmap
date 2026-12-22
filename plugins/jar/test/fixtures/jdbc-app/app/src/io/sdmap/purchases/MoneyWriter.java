// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.purchases;

import org.springframework.core.convert.converter.Converter;

/** Stores an amount in one column. */
public class MoneyWriter implements Converter<Money, Long> {
    @Override
    public Long convert(Money source) {
        return source.cents();
    }
}

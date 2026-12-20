// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only
package io.sdmap.aspects;

import java.io.IOException;
import org.springframework.resilience.annotation.ConcurrencyLimit;
import org.springframework.retry.annotation.Recover;
import org.springframework.retry.annotation.Retryable;
import org.springframework.stereotype.Component;

/** Retries with Spring Retry and with Spring 7, and limits concurrency. */
@Component
public class StockClient {
    @Retryable(retryFor = IOException.class, maxAttempts = 5)
    public int stock(long id) throws IOException {
        return 0;
    }

    @Recover
    public int noStock(IOException e, long id) {
        return 0;
    }

    @org.springframework.resilience.annotation.Retryable(includes = IOException.class, maxRetries = 2)
    @ConcurrencyLimit(4)
    public int reserve(long id) throws IOException {
        return 0;
    }
}

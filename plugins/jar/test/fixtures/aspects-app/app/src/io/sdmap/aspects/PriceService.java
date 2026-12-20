// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only
package io.sdmap.aspects;

import org.springframework.cache.annotation.CacheConfig;
import org.springframework.cache.annotation.CacheEvict;
import org.springframework.cache.annotation.CachePut;
import org.springframework.cache.annotation.Cacheable;
import org.springframework.cache.annotation.Caching;
import org.springframework.stereotype.Service;

/** Cached prices, with the cache named once for the class. */
@Service
@CacheConfig(cacheNames = "prices")
public class PriceService {
    @Cacheable(key = "#id", unless = "#result == null")
    public String price(long id) {
        return "";
    }

    @CacheEvict(allEntries = true)
    public void clear() {
    }

    @Caching(put = @CachePut(cacheNames = "prices"), evict = @CacheEvict(cacheNames = "offers"))
    public String update(long id) {
        return "";
    }
}

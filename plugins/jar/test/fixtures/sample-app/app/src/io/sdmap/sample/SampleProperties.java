// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.sample;

import org.springframework.boot.context.properties.ConfigurationProperties;

/** Settings under the prefix "sample". */
@ConfigurationProperties(prefix = "sample")
public class SampleProperties {
    private int pageSize = 10;

    public int getPageSize() {
        return pageSize;
    }

    public void setPageSize(int pageSize) {
        this.pageSize = pageSize;
    }
}

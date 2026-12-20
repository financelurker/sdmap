// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.shop.shipping;

import org.springframework.beans.factory.annotation.Value;
import org.springframework.context.annotation.PropertySource;
import org.springframework.stereotype.Service;

/** Shipping settings from the environment and a file outside the JAR. */
@Service
@PropertySource(value = "file:${SHOP_HOME}/shipping.properties", ignoreResourceNotFound = true)
public class ShippingSettings {
    @Value("${shipping.carrier}")
    String carrier;

    @Value("${shipping.retries:3}")
    String retries;

    public String region() {
        return System.getenv("SHOP_REGION");
    }

    public String debug() {
        return System.getProperty("shop.debug", "false");
    }
}

// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.shop.shipping;

import jakarta.validation.constraints.NotBlank;
import org.springframework.boot.context.properties.ConfigurationProperties;
import org.springframework.validation.annotation.Validated;

/** Validated mail settings: the host must be set. */
@ConfigurationProperties(prefix = "mail")
@Validated
public class MailSettings {
    @NotBlank
    private String host;

    private int port = 25;

    public String getHost() {
        return host;
    }

    public int getPort() {
        return port;
    }
}

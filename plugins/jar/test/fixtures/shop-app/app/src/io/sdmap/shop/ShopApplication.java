// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.shop;

import io.sdmap.shop.order.OrderRepositoryBase;
import org.springframework.boot.autoconfigure.SpringBootApplication;
import org.springframework.data.jpa.repository.config.EnableJpaRepositories;

/** The shop application. */
@SpringBootApplication
@EnableJpaRepositories(basePackages = "io.sdmap.shop.order", repositoryBaseClass = OrderRepositoryBase.class)
public class ShopApplication {
    public static void main(String[] args) {}
}

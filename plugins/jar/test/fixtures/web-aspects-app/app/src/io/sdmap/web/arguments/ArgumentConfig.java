// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only
package io.sdmap.web.arguments;

import java.util.List;
import org.springframework.context.annotation.Configuration;
import org.springframework.web.method.support.HandlerMethodArgumentResolver;
import org.springframework.web.servlet.config.annotation.WebMvcConfigurer;

/** Adds the resolvers, which are asked in this order. */
@Configuration
public class ArgumentConfig implements WebMvcConfigurer {
    private final TenantResolver tenantResolver;

    public ArgumentConfig(TenantResolver tenantResolver) {
        this.tenantResolver = tenantResolver;
    }

    @Override
    public void addArgumentResolvers(List<HandlerMethodArgumentResolver> resolvers) {
        resolvers.add(new UserResolver());
        resolvers.add(new AccountResolver());
        resolvers.add(pageResolver());
        resolvers.add(tenantResolver);
        resolvers.add(new CurrentResolver());
        resolvers.add(new OtherResolver());
    }

    private PageResolver pageResolver() {
        return new PageResolver();
    }
}

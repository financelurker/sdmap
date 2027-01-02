// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.shop.label;

import org.springframework.data.jpa.repository.config.EnableJpaRepositories;

/** The repositories of this package get their base class from a factory. */
@EnableJpaRepositories(repositoryFactoryBeanClass = LabelFactoryBean.class)
public class LabelConfig {}

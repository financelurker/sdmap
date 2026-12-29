// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.cb.base;

import org.springframework.context.annotation.Configuration;
import org.springframework.data.jpa.repository.config.EnableJpaRepositories;

/** Gives the repositories of this package their own base class. */
@Configuration
@EnableJpaRepositories(repositoryBaseClass = Base.class)
public class BaseConfig {}

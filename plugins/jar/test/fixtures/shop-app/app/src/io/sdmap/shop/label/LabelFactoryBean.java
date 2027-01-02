// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.shop.label;

import jakarta.persistence.EntityManager;
import org.springframework.data.jpa.repository.support.JpaRepositoryFactory;
import org.springframework.data.jpa.repository.support.JpaRepositoryFactoryBean;

/** Makes the factory of the repositories and sets its base class. */
public class LabelFactoryBean<T> extends JpaRepositoryFactoryBean<T> {
    @Override
    protected JpaRepositoryFactory createRepositoryFactory(EntityManager em) {
        JpaRepositoryFactory factory = new JpaRepositoryFactory(em);
        factory.setRepositoryBaseClass(LabelBase.class);
        return factory;
    }
}

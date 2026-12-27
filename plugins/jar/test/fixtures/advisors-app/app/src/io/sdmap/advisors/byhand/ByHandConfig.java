// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.advisors.byhand;

import org.aopalliance.intercept.MethodInterceptor;
import org.springframework.aop.framework.ProxyFactory;
import org.springframework.aop.framework.ProxyFactoryBean;
import org.springframework.aop.framework.autoproxy.BeanNameAutoProxyCreator;
import org.springframework.aop.support.NameMatchMethodPointcutAdvisor;
import org.springframework.context.annotation.Bean;
import org.springframework.context.annotation.Configuration;

/** Proxies that the application makes itself. */
@Configuration
public class ByHandConfig {
    @Bean
    public MethodInterceptor first() {
        return i -> i.proceed();
    }

    @Bean
    public MethodInterceptor second() {
        return i -> i.proceed();
    }

    @Bean
    public MethodInterceptor unused() {
        return i -> i.proceed();
    }

    @Bean
    public BeanNameAutoProxyCreator byName() {
        BeanNameAutoProxyCreator creator = new BeanNameAutoProxyCreator();
        creator.setProxyTargetClass(true);
        creator.setBeanNames("cellar*", "attic");
        creator.setInterceptorNames("second", "first");
        return creator;
    }

    @Bean
    public ProxyFactoryBean front() {
        ProxyFactoryBean factory = new ProxyFactoryBean();
        factory.setTarget(new FrontDoor());
        factory.setInterceptorNames("first");
        return factory;
    }

    @Bean
    public Door back() {
        NameMatchMethodPointcutAdvisor closing =
                new NameMatchMethodPointcutAdvisor((MethodInterceptor) i -> i.proceed());
        closing.setMappedNames("close");
        ProxyFactory factory = new ProxyFactory(new BackDoor());
        factory.addAdvice((MethodInterceptor) i -> i.proceed());
        factory.addAdvisor(closing);
        factory.addAdvice(0, (MethodInterceptor) i -> null);
        return (Door) factory.getProxy();
    }

    @Bean
    public Door shared(SharedDoor door) {
        ProxyFactory factory = new ProxyFactory(door);
        factory.addAdvice((MethodInterceptor) i -> i.proceed());
        return (Door) factory.getProxy();
    }

    @Bean
    public ProxyFactoryBean lost() {
        ProxyFactoryBean factory = new ProxyFactoryBean();
        factory.setTarget(System.getProperties().get("door"));
        factory.setInterceptorNames("first");
        return factory;
    }
}

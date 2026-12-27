// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.advisors;

import org.aopalliance.aop.Advice;
import org.aopalliance.intercept.MethodInterceptor;
import org.springframework.aop.Advisor;
import org.springframework.aop.Pointcut;
import org.springframework.aop.aspectj.AspectJExpressionPointcut;
import org.springframework.aop.aspectj.AspectJExpressionPointcutAdvisor;
import org.springframework.aop.support.ComposablePointcut;
import org.springframework.aop.support.DefaultPointcutAdvisor;
import org.springframework.aop.support.NameMatchMethodPointcut;
import org.springframework.aop.support.NameMatchMethodPointcutAdvisor;
import org.springframework.aop.support.RegexpMethodPointcutAdvisor;
import org.springframework.aop.support.annotation.AnnotationMatchingPointcut;
import org.springframework.context.annotation.Bean;
import org.springframework.context.annotation.Configuration;

/** One advisor per kind of pointcut and of advice. */
@Configuration
public class AdvisorConfig {
    @Bean
    public Advisor expression() {
        AspectJExpressionPointcut pointcut = new AspectJExpressionPointcut();
        pointcut.setExpression("execution(* io.sdmap.advisors.Orders.find(..))");
        return new DefaultPointcutAdvisor(pointcut, (MethodInterceptor) i -> i.proceed());
    }

    @Bean
    public Advisor expressionAdvisor() {
        AspectJExpressionPointcutAdvisor advisor = new AspectJExpressionPointcutAdvisor();
        advisor.setExpression("within(io.sdmap.advisors.Carts)");
        advisor.setAdvice((MethodInterceptor) i -> i.proceed());
        advisor.setOrder(7);
        return advisor;
    }

    @Bean
    public Advisor methodAnnotation() {
        return new DefaultPointcutAdvisor(
                AnnotationMatchingPointcut.forMethodAnnotation(Marked.class), (MethodInterceptor) i -> i.proceed());
    }

    @Bean
    public Advisor classAnnotation() {
        return new DefaultPointcutAdvisor(
                new AnnotationMatchingPointcut(Marked.class), (MethodInterceptor) i -> i.proceed());
    }

    @Bean
    public Advisor names() {
        NameMatchMethodPointcutAdvisor advisor = new NameMatchMethodPointcutAdvisor((MethodInterceptor) i -> i.proceed());
        advisor.setMappedNames("save*", "fill");
        return advisor;
    }

    @Bean
    public Advisor regexp() {
        return new RegexpMethodPointcutAdvisor(".*Orders[.]save", (MethodInterceptor) i -> i.proceed());
    }

    @Bean
    public Advisor union() {
        return new DefaultPointcutAdvisor(
                new ComposablePointcut(orders()).union(new NameMatchMethodPointcut().addMethodName("fill")),
                (MethodInterceptor) i -> i.proceed());
    }

    @Bean
    public Advisor intersection() {
        return new DefaultPointcutAdvisor(
                new ComposablePointcut(orders())
                        .intersection(new NameMatchMethodPointcut().addMethodName("find")),
                (MethodInterceptor) i -> i.proceed());
    }

    @Bean
    public Advisor everything() {
        return new DefaultPointcutAdvisor((MethodInterceptor) i -> i.proceed());
    }

    @Bean
    public Advisor ownPointcut() {
        return new DefaultPointcutAdvisor(new OwnPointcut(), (MethodInterceptor) i -> i.proceed());
    }

    @Bean
    public Advisor computedPointcut() {
        AspectJExpressionPointcut pointcut = new AspectJExpressionPointcut();
        pointcut.setExpression(System.getProperty("pointcut"));
        return new DefaultPointcutAdvisor(pointcut, (MethodInterceptor) i -> i.proceed());
    }

    @Bean
    public Advisor before() {
        return new DefaultPointcutAdvisor(orders(), new Advices.Before());
    }

    @Bean
    public Advisor returned() {
        return new DefaultPointcutAdvisor(orders(), new Advices.Returned());
    }

    @Bean
    public Advisor failed() {
        return new DefaultPointcutAdvisor(orders(), new Advices.Failed());
    }

    @Bean
    public Advisor off() {
        return new DefaultPointcutAdvisor(orders(), new Advices.Off());
    }

    @Bean
    public Advisor injected(Advices.Injected advice) {
        return new DefaultPointcutAdvisor(orders(), advice);
    }

    @Bean
    public Advisor computedAdvice() {
        return new DefaultPointcutAdvisor(orders(), (Advice) System.getProperties().get("advice"));
    }

    @Bean
    public Advisor helped() {
        return advisor("within(io.sdmap.advisors.Carts)", (MethodInterceptor) i -> i.proceed());
    }

    private static Advisor advisor(String expression, Advice advice) {
        AspectJExpressionPointcut pointcut = new AspectJExpressionPointcut();
        pointcut.setExpression(expression);
        return new DefaultPointcutAdvisor(pointcut, advice);
    }

    /** What several advisors select. */
    private static Pointcut orders() {
        AspectJExpressionPointcut pointcut = new AspectJExpressionPointcut();
        pointcut.setExpression("within(io.sdmap.advisors.Orders)");
        return pointcut;
    }
}

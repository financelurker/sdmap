// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.secure.config;

import com.partner.PartnerRules;
import org.springframework.context.annotation.Bean;
import org.springframework.context.annotation.Configuration;
import org.springframework.core.annotation.Order;
import org.springframework.security.config.Customizer;
import org.springframework.security.config.annotation.web.builders.HttpSecurity;
import org.springframework.security.config.annotation.web.configurers.AuthorizeHttpRequestsConfigurer;
import org.springframework.security.web.SecurityFilterChain;

/** Filter chains whose rules other methods add. */
@Configuration
public class StaffSecurityConfig {
    private StaffRules shift;

    @Bean
    @Order(-4)
    public SecurityFilterChain area(HttpSecurity http) throws Exception {
        limit(http, "/staff/area/**");
        http.authorizeHttpRequests(auth -> {
            desk(auth);
            admins(auth, "/staff/area/keys");
            admins(auth, "/staff/area/vault");
            only(auth.requestMatchers("/staff/area/plans"), "PLANNER");
            auth.requestMatchers("/staff/area/**").hasRole("USER");
            late(auth);
        });
        return http.build();
    }

    @Bean
    @Order(-3)
    public SecurityFilterChain made(HttpSecurity http) throws Exception {
        return http.securityMatcher("/staff/made/**").authorizeHttpRequests(rules()).build();
    }

    @Bean
    @Order(-2)
    public SecurityFilterChain vendor(HttpSecurity http) throws Exception {
        return http.securityMatcher("/staff/vendor/**")
                .authorizeHttpRequests(auth -> {
                    admins(auth, "/staff/vendor/first");
                    PartnerRules.add(auth);
                    auth.anyRequest().hasRole("USER");
                })
                .build();
    }

    @Bean
    @Order(-1)
    public SecurityFilterChain shift(HttpSecurity http) throws Exception {
        return http.securityMatcher("/staff/shift/**")
                .authorizeHttpRequests(auth -> {
                    shift.add(auth);
                    auth.anyRequest().hasRole("USER");
                })
                .build();
    }

    private void limit(HttpSecurity http, String pattern) {
        http.securityMatcher(pattern);
    }

    private static void desk(
            AuthorizeHttpRequestsConfigurer<HttpSecurity>.AuthorizationManagerRequestMatcherRegistry auth) {
        auth.requestMatchers("/staff/area/desk").permitAll();
    }

    private static void admins(
            AuthorizeHttpRequestsConfigurer<HttpSecurity>.AuthorizationManagerRequestMatcherRegistry auth,
            String pattern) {
        only(auth.requestMatchers(pattern), "ADMIN");
    }

    private static void only(AuthorizeHttpRequestsConfigurer<HttpSecurity>.AuthorizedUrl url, String role) {
        url.hasRole(role);
    }

    private static void late(
            AuthorizeHttpRequestsConfigurer<HttpSecurity>.AuthorizationManagerRequestMatcherRegistry auth) {
        auth.requestMatchers("/staff/area/lost").denyAll();
    }

    private static Customizer<
                    AuthorizeHttpRequestsConfigurer<HttpSecurity>.AuthorizationManagerRequestMatcherRegistry>
            rules() {
        return auth -> auth.requestMatchers("/staff/made/keys").hasRole("ADMIN").anyRequest().hasRole("USER");
    }
}

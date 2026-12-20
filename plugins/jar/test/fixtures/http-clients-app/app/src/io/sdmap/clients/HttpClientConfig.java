// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.clients;

import java.util.ArrayList;
import java.util.List;
import org.springframework.boot.web.client.RestTemplateBuilder;
import org.springframework.boot.web.client.RestTemplateCustomizer;
import org.springframework.context.annotation.Bean;
import org.springframework.context.annotation.Configuration;
import org.springframework.http.client.ClientHttpRequestInterceptor;
import org.springframework.web.client.RestClient;
import org.springframework.web.client.RestTemplate;
import org.springframework.web.reactive.function.client.WebClient;

/** The HTTP clients of the application, each with its interceptors. */
@Configuration
public class HttpClientConfig {
    @Bean
    public RestTemplateCustomizer timing() {
        return template -> template.getInterceptors().add(new TimingInterceptor());
    }

    @Bean
    public RestTemplate paymentClient(RestTemplateBuilder builder) {
        return builder.additionalInterceptors(new AuthInterceptor()).build();
    }

    @Bean
    public RestTemplate auditClient(RestTemplateBuilder builder, TracingInterceptor tracing) {
        return builder.additionalInterceptors(tracing, new AuthInterceptor()).build();
    }

    @Bean
    public RestTemplate ledgerClient(TracingInterceptor tracing) {
        RestTemplate template = new RestTemplate();
        template.setInterceptors(List.of(tracing));
        template.getInterceptors().add(new AuthInterceptor());
        return template;
    }

    @Bean
    public RestTemplate journalClient() {
        List<ClientHttpRequestInterceptor> interceptors = new ArrayList<>();
        interceptors.add(new AuthInterceptor());
        RestTemplate template = new RestTemplate();
        template.setInterceptors(interceptors);
        return template;
    }

    @Bean
    public RestClient catalogClient() {
        return RestClient.builder()
                .baseUrl("http://catalog")
                .requestInterceptor(new AuthInterceptor())
                .requestInterceptor((request, body, execution) -> execution.execute(request, body))
                .build();
    }

    @Bean("stockClient")
    public WebClient stock() {
        return WebClient.builder().baseUrl("http://stock").filter(new LoggingFilter()).build();
    }
}

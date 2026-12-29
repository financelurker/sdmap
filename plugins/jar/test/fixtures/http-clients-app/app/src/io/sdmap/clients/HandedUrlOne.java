// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.clients;

import org.springframework.context.annotation.Profile;
import org.springframework.stereotype.Service;
import org.springframework.web.client.RestTemplate;

/** One of two beans of HandedUrl, which all use the address. */
@Service
@Profile("one")
public class HandedUrlOne implements HandedUrl {
  private final RestTemplate paymentClient;

  public HandedUrlOne(RestTemplate paymentClient) {
    this.paymentClient = paymentClient;
  }

  @Override
  public void use(String url) {
    paymentClient.getForObject(url, String.class);
  }
}

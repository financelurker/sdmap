// SPDX-FileCopyrightText: 2026 financelurker
// SPDX-License-Identifier: AGPL-3.0-only

package io.sdmap.clients;

import org.springframework.stereotype.Service;
import org.springframework.web.client.RestTemplate;

/** Hands an address on to methods of its own, which may not use it. */
@Service
public class HandedRequests {
  private final RestTemplate paymentClient;
  private final RestTemplate auditClient;
  private final HandedUrl beans;
  private boolean on;

  public HandedRequests(
      RestTemplate paymentClient,
      RestTemplate auditClient,
      HandedUrl beans) {
    this.paymentClient = paymentClient;
    this.auditClient = auditClient;
    this.beans = beans;
  }

  public void sure() throws Exception {
    surely("http://handed:8080/sure");
  }

  public void possible() throws Exception {
    perhaps("http://handed:8080/possible");
  }

  public void both() throws Exception {
    either("http://handed:8080/both");
  }

  public void clients() {
    onOneOf("http://handed:8080/clients");
  }

  public void beans() {
    beans.use("http://handed:8080/beans");
  }

  public void caught() {
    tried("http://handed:8080/caught");
  }

  private void surely(String url) throws Exception {
    paymentClient.getForObject(url, String.class);
  }

  private void perhaps(String url) throws Exception {
    if (on) {
      paymentClient.getForObject(url, String.class);
    }
  }

  private void either(String url) throws Exception {
    if (on) {
      paymentClient.getForObject(url, String.class);
    } else {
      paymentClient.getForObject(url, Object.class);
    }
  }

  private void onOneOf(String url) {
    if (on) {
      paymentClient.getForObject(url, String.class);
    } else {
      auditClient.getForObject(url, String.class);
    }
  }

  private void tried(String url) {
    try {
      check();
      paymentClient.getForObject(url, String.class);
    } catch (Exception e) {
      on = false;
    }
  }

  private void check() throws Exception {
    if (!on) throw new Exception();
  }
}

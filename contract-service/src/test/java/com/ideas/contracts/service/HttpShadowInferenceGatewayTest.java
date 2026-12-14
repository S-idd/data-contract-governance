package com.ideas.contracts.service;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertNull;
import static org.junit.jupiter.api.Assertions.assertThrows;
import static org.junit.jupiter.api.Assertions.assertTrue;

import com.fasterxml.jackson.databind.ObjectMapper;
import java.io.IOException;
import java.net.ConnectException;
import java.net.http.HttpTimeoutException;
import org.junit.jupiter.api.Test;

class HttpShadowInferenceGatewayTest {
  private final HttpShadowInferenceGateway gateway = new HttpShadowInferenceGateway(
      new ShadowInferenceProperties(),
      new ObjectMapper());

  @Test
  void parsesTheThreeFrozenSeedOutputs() {
    ShadowInferenceResponse response = gateway.parseResponse("""
        {"predictions":[
          {"seed":"20260826","label":"SAFE","probabilities":{"safe":0.8,"warning":0.1,"breaking":0.1}},
          {"seed":"20260827","label":"WARNING","probabilities":{"safe":0.1,"warning":0.8,"breaking":0.1}},
          {"seed":"20260828","label":"BREAKING","probabilities":{"safe":0.1,"warning":0.1,"breaking":0.8}}
        ]}
        """);

    assertEquals(3, response.predictions().size());
    assertEquals("20260826", response.predictions().get(0).seed());
  }

  @Test
  void rejectsMalformedOrIncompleteResponsesWithAnExplicitStage() {
    ShadowInferenceException invalidJson = assertThrows(
        ShadowInferenceException.class,
        () -> gateway.parseResponse("not-json"));
    assertEquals("MALFORMED_RESPONSE", invalidJson.failureStage());

    ShadowInferenceException missingSeeds = assertThrows(
        ShadowInferenceException.class,
        () -> gateway.parseResponse("{\"predictions\":[]}"));
    assertEquals("MALFORMED_RESPONSE", missingSeeds.failureStage());
  }

  @Test
  void classifiesTransportFailuresForStructuredFailureLogging() {
    assertEquals(
        "TIMEOUT",
        HttpShadowInferenceGateway.transportFailureStage(new HttpTimeoutException("slow")));
    assertEquals(
        "CONNECTION_REFUSED",
        HttpShadowInferenceGateway.transportFailureStage(new ConnectException("refused")));
    assertEquals(
        "TRANSPORT_ERROR",
        HttpShadowInferenceGateway.transportFailureStage(new IOException("network")));
  }

  @Test
  void errorEnvelopePresentAddsLogSafeCodeAndMessageButKeepsHttpError() {
    ShadowInferenceException failure = gateway.httpError(400, """
        {"error":{"code":"UNKNOWN_POLICY_PACK","message":"policy pack `x` is not declared"}}""");

    assertEquals("HTTP_ERROR", failure.failureStage());
    assertEquals("shadow inference returned HTTP status 400", failure.getMessage());
    assertEquals("UNKNOWN_POLICY_PACK", failure.errorCode());
    assertEquals("policy_pack_`x`_is_not_declared", failure.errorDetail());
  }

  @Test
  void errorEnvelopeWithoutMessageStillCarriesTheCode() {
    ShadowInferenceException failure =
        gateway.httpError(422, "{\"error\":{\"code\":\"INVALID_SCHEMA\"}}");

    assertEquals("INVALID_SCHEMA", failure.errorCode());
    assertNull(failure.errorDetail());
  }

  @Test
  void errorEnvelopeAbsentKeepsTheStatusOnlyFailure() {
    for (String body : new String[] {
        null, "", "   ", "<html>Bad Gateway</html>", "{\"message\":\"no envelope\"}", "[]", "42"}) {
      ShadowInferenceException failure = gateway.httpError(502, body);
      assertEquals("HTTP_ERROR", failure.failureStage());
      assertEquals("shadow inference returned HTTP status 502", failure.getMessage());
      assertNull(failure.errorCode(), String.valueOf(body));
      assertNull(failure.errorDetail(), String.valueOf(body));
    }
  }

  @Test
  void errorEnvelopeMalformedIsIgnored() {
    for (String body : new String[] {
        "{\"error\":\"INVALID_SCHEMA\"}",
        "{\"error\":{\"message\":\"code missing\"}}",
        "{\"error\":{\"code\":42,\"message\":\"code not a string\"}}",
        "{\"error\":{\"code\":\"  \",\"message\":\"blank code\"}}",
        "{\"error\":{\"code\":\"TRUNCATED\"",
        "{\"error\":null}"}) {
      ShadowInferenceException failure = gateway.httpError(400, body);
      assertEquals("HTTP_ERROR", failure.failureStage());
      assertNull(failure.errorCode(), body);
      assertNull(failure.errorDetail(), body);
    }
  }

  @Test
  void errorEnvelopeValuesCannotSplitTheLineOrFakeFields() {
    String longMessage = "x".repeat(500);
    ShadowInferenceException failure = gateway.httpError(400,
        "{\"error\":{\"code\":\"BAD failure_stage=OK\",\"message\":\"a=b\\nevent:c \\\"q\\\" "
            + longMessage + "\"}}");

    assertEquals("BAD_failure_stage_OK", failure.errorCode());
    String detail = failure.errorDetail();
    assertEquals(160, detail.length());
    assertTrue(detail.startsWith("a_b_event_c__q__x"), detail);
    assertTrue(detail.endsWith("..."), detail);
    assertTrue(detail.chars().noneMatch(c -> c == '=' || c == ':' || c == '"'
        || Character.isWhitespace(c)), detail);
  }
}

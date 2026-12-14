package com.ideas.contracts.service;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertFalse;
import static org.junit.jupiter.api.Assertions.assertNotNull;
import static org.junit.jupiter.api.Assertions.assertNull;
import static org.junit.jupiter.api.Assertions.assertThrows;
import static org.junit.jupiter.api.Assertions.assertTrue;

import com.fasterxml.jackson.databind.JsonNode;
import com.fasterxml.jackson.databind.ObjectMapper;
import com.ideas.contracts.core.CheckStatus;
import com.ideas.contracts.core.CompatibilityMode;
import com.ideas.contracts.core.CompatibilityResult;
import com.sun.net.httpserver.HttpServer;
import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.net.InetAddress;
import java.net.InetSocketAddress;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.security.MessageDigest;
import java.time.Duration;
import java.util.ArrayList;
import java.util.HexFormat;
import java.util.List;
import java.util.concurrent.atomic.AtomicReference;
import java.util.stream.Stream;
import org.junit.jupiter.api.AfterEach;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.extension.ExtendWith;
import org.junit.jupiter.api.io.TempDir;
import org.junit.jupiter.params.ParameterizedTest;
import org.junit.jupiter.params.provider.MethodSource;
import org.springframework.boot.test.system.CapturedOutput;
import org.springframework.boot.test.system.OutputCaptureExtension;

/**
 * Replays the dcgaimodel shadow-inference API v1 contract fixtures (vendored by
 * scripts/dev/sync-shadow-contract.sh, pinned in SOURCE) against DCG's request building and
 * HttpShadowInferenceGateway. The model is advisory: every error case must fail open.
 */
@ExtendWith(OutputCaptureExtension.class)
class ShadowInferenceContractTest {
  private static final String FIXTURES = "/shadow-inference-contract/v1/";
  private static final ObjectMapper MAPPER = new ObjectMapper();

  @TempDir
  Path tempDir;

  private HttpServer server;
  private final AtomicReference<RecordedRequest> lastRequest = new AtomicReference<>();

  @AfterEach
  void stopServer() {
    if (server != null) {
      server.stop(0);
    }
  }

  @Test
  void vendoredFixturesMatchTheirIndexHashesAndSource() throws Exception {
    JsonNode index = index();
    assertEquals("shadow-inference", index.get("contract").asText());
    assertEquals("v1", index.get("version").asText());
    assertEquals("POST", index.get("method").asText());
    assertEquals("/v1/shadow/predict", index.get("path").asText());
    for (JsonNode testCase : index.get("cases")) {
      for (String key : List.of("request", "response")) {
        String file = testCase.get(key).asText();
        String actual = HexFormat.of().formatHex(
            MessageDigest.getInstance("SHA-256").digest(fixtureBytes(file)));
        assertEquals(testCase.get(key + "_sha256").asText(), actual, file);
      }
    }
    String source = fixture("SOURCE");
    assertTrue(source.contains("repo=S-idd/dcgaimodel\n"), source);
    assertTrue(source.matches("(?s).*\\bcommit=[0-9a-f]{40}\n.*"), source);
  }

  @Test
  void requestBuiltLikeCheckRunnerMatchesTheContractRequest(CapturedOutput output)
      throws Exception {
    JsonNode expected = MAPPER.readTree(fixtureBytes("request.json"));
    startServer(200, fixtureBytes("response-200.json"));

    // CheckRunner hands the observer the stored schema files and the policy pack name; the
    // observer parses them and the gateway serializes the request. Write the fixture's inputs
    // as files (pretty-printed, so the test does not depend on byte layout) and run that path.
    Path base = tempDir.resolve("base.json");
    Path candidate = tempDir.resolve("candidate.json");
    Files.writeString(base, MAPPER.writerWithDefaultPrettyPrinter()
        .writeValueAsString(expected.get("base_schema")));
    Files.writeString(candidate, MAPPER.writerWithDefaultPrettyPrinter()
        .writeValueAsString(expected.get("candidate_schema")));
    observer().observe(observation(base, candidate, expected.get("policy_pack").asText()));

    RecordedRequest sent = lastRequest.get();
    assertNotNull(sent, "gateway did not call the model service");
    JsonNode index = index();
    assertEquals(index.get("method").asText(), sent.method());
    assertEquals(index.get("path").asText(), sent.path());
    assertEquals(index.get("request_content_type").asText(), sent.contentType());
    JsonNode actual = MAPPER.readTree(sent.body());
    assertEquals(fieldNames(expected), fieldNames(actual));
    assertEquals(expected, actual);
    assertTrue(output.toString().contains("event=shadow_inference_prediction"));
  }

  @Test
  void requestRecordSerializesToTheContractFieldNames() throws Exception {
    JsonNode expected = MAPPER.readTree(fixtureBytes("request.json"));
    ShadowInferenceRequest request = new ShadowInferenceRequest(
        expected.get("base_schema"),
        expected.get("candidate_schema"),
        expected.get("policy_pack").asText());
    JsonNode actual = MAPPER.readTree(MAPPER.writeValueAsBytes(request));
    assertEquals(List.of("base_schema", "candidate_schema", "policy_pack"), fieldNames(actual));
    assertEquals(expected, actual);
  }

  @Test
  void gatewayAcceptsAndMapsTheContract200ResponseExactly() throws Exception {
    byte[] body = fixtureBytes("response-200.json");
    startServer(200, body);

    ShadowInferenceResponse response = gateway().predict(contractRequest());

    JsonNode expected = MAPPER.readTree(body).get("predictions");
    assertEquals(3, expected.size());
    assertEquals(expected.size(), response.predictions().size());
    for (int i = 0; i < expected.size(); i++) {
      JsonNode want = expected.get(i);
      ShadowInferenceResponse.SeedPrediction got = response.predictions().get(i);
      assertEquals(want.get("seed").asText(), got.seed());
      assertEquals(want.get("label").asText(), got.label());
      JsonNode p = want.get("probabilities");
      assertBitEqual(p.get("safe").doubleValue(), got.probabilities().safe());
      assertBitEqual(p.get("warning").doubleValue(), got.probabilities().warning());
      assertBitEqual(p.get("breaking").doubleValue(), got.probabilities().breaking());
    }
    assertEquals(
        List.of("20260826", "20260827", "20260828"),
        response.predictions().stream().map(ShadowInferenceResponse.SeedPrediction::seed).toList());
  }

  static Stream<String> errorCases() throws IOException {
    List<String> names = new ArrayList<>();
    for (JsonNode testCase : index().get("cases")) {
      if (testCase.get("status").asInt() != 200) {
        names.add(testCase.get("name").asText());
      }
    }
    return names.stream();
  }

  @ParameterizedTest(name = "{0}")
  @MethodSource("errorCases")
  void gatewayFailsOpenOnEveryContractErrorCaseAndLogsItsCode(
      String caseName, CapturedOutput output) throws Exception {
    JsonNode testCase = caseNamed(caseName);
    int status = testCase.get("status").asInt();
    byte[] body = fixtureBytes(testCase.get("response").asText());
    String code = MAPPER.readTree(body).get("error").get("code").asText();
    startServer(status, body);

    ShadowInferenceException failure = assertThrows(
        ShadowInferenceException.class, () -> gateway().predict(contractRequest()));
    assertEquals("HTTP_ERROR", failure.failureStage());
    assertEquals("shadow inference returned HTTP status " + status, failure.getMessage());
    assertEquals(code, failure.errorCode());
    assertNotNull(failure.errorDetail());

    // Through the observer the failure is logged and swallowed: nothing reaches the caller.
    Path base = tempDir.resolve("base.json");
    Path candidate = tempDir.resolve("candidate.json");
    Files.writeString(base, "{\"type\":\"object\"}");
    Files.writeString(candidate, "{\"type\":\"object\"}");
    observer().observe(observation(base, candidate, "baseline"));

    String failedLine = output.toString().lines()
        .filter(line -> line.contains("event=shadow_inference_call_failed"))
        .reduce((first, second) -> second)
        .orElseThrow();
    assertTrue(failedLine.contains("role=LOG_ONLY"), failedLine);
    assertTrue(failedLine.contains("authoritative_status=PASS"), failedLine);
    assertTrue(failedLine.contains(
        "failure_stage=HTTP_ERROR error_type=ShadowInferenceException"
            + " error_message=shadow_inference_returned_HTTP_status_" + status
            + " error_code=" + code + " error_detail="), failedLine);
    assertFalse(output.toString().contains("event=shadow_inference_prediction"));
  }

  @Test
  void gatewayFailsOpenWithoutAnErrorCodeWhenTheBodyIsNotTheEnvelope() throws Exception {
    startServer(503, "<html>upstream unavailable</html>".getBytes(StandardCharsets.UTF_8));
    ShadowInferenceException failure = assertThrows(
        ShadowInferenceException.class, () -> gateway().predict(contractRequest()));
    assertEquals("HTTP_ERROR", failure.failureStage());
    assertNull(failure.errorCode());
    assertNull(failure.errorDetail());
  }

  private void startServer(int status, byte[] body) throws IOException {
    server = HttpServer.create(new InetSocketAddress(InetAddress.getLoopbackAddress(), 0), 0);
    server.createContext("/", exchange -> {
      try (InputStream in = exchange.getRequestBody()) {
        lastRequest.set(new RecordedRequest(
            exchange.getRequestMethod(),
            exchange.getRequestURI().getPath(),
            exchange.getRequestHeaders().getFirst("Content-Type"),
            new String(in.readAllBytes(), StandardCharsets.UTF_8)));
      }
      exchange.getResponseHeaders().set("Content-Type", "application/json");
      exchange.sendResponseHeaders(status, body.length);
      try (OutputStream out = exchange.getResponseBody()) {
        out.write(body);
      }
    });
    server.start();
  }

  private ShadowInferenceProperties properties() {
    ShadowInferenceProperties properties = new ShadowInferenceProperties();
    properties.setEnabled(true);
    properties.setTimeout(Duration.ofSeconds(5));
    properties.setEndpoint("http://127.0.0.1:" + server.getAddress().getPort()
        + "/v1/shadow/predict");
    return properties;
  }

  private HttpShadowInferenceGateway gateway() {
    return new HttpShadowInferenceGateway(properties(), MAPPER);
  }

  private ShadowInferenceObserver observer() {
    ShadowInferenceProperties properties = properties();
    return new ShadowInferenceObserver(
        properties, new HttpShadowInferenceGateway(properties, MAPPER), MAPPER, Runnable::run);
  }

  private static ShadowInferenceRequest contractRequest() throws IOException {
    JsonNode request = MAPPER.readTree(fixtureBytes("request.json"));
    return new ShadowInferenceRequest(
        request.get("base_schema"),
        request.get("candidate_schema"),
        request.get("policy_pack").asText());
  }

  private static ShadowInferenceObservation observation(
      Path base, Path candidate, String policyPack) {
    return new ShadowInferenceObservation(
        "contract.shadow-v1",
        "run-contract-v1",
        "v1",
        "v2",
        "abc123",
        base,
        candidate,
        CompatibilityMode.BACKWARD,
        policyPack,
        new CompatibilityResult(CheckStatus.PASS, List.of(), List.of()));
  }

  private static JsonNode caseNamed(String name) throws IOException {
    for (JsonNode testCase : index().get("cases")) {
      if (testCase.get("name").asText().equals(name)) {
        return testCase;
      }
    }
    throw new AssertionError("no case " + name);
  }

  private static JsonNode index() throws IOException {
    return MAPPER.readTree(fixtureBytes("index.json"));
  }

  private static String fixture(String name) throws IOException {
    return new String(fixtureBytes(name), StandardCharsets.UTF_8);
  }

  private static byte[] fixtureBytes(String name) throws IOException {
    try (InputStream in = ShadowInferenceContractTest.class.getResourceAsStream(FIXTURES + name)) {
      assertNotNull(in, "missing vendored fixture " + name
          + "; run scripts/dev/sync-shadow-contract.sh <commit>");
      return in.readAllBytes();
    }
  }

  private static List<String> fieldNames(JsonNode node) {
    List<String> names = new ArrayList<>();
    node.fieldNames().forEachRemaining(names::add);
    return names;
  }

  private static void assertBitEqual(double expected, double actual) {
    assertEquals(Double.doubleToRawLongBits(expected), Double.doubleToRawLongBits(actual),
        expected + " vs " + actual);
  }

  private record RecordedRequest(String method, String path, String contentType, String body) {}
}

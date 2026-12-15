package com.ideas.contracts.starter;

import static org.junit.jupiter.api.Assertions.assertDoesNotThrow;
import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertThrows;

import com.fasterxml.jackson.databind.ObjectMapper;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.Map;
import org.junit.jupiter.api.BeforeAll;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.io.TempDir;

/**
 * Pins the exact text of {@link ContractPayloadValidationException} messages.
 *
 * <p>Applications using the starter (IEMS among them) see this text in their error responses, so it
 * must not change when the JSON Schema library is upgraded. Each payload breaks exactly one rule,
 * so the validator returns a single, deterministic message.
 */
class ContractPayloadValidatorMessageFormatTest {
  private static final String CONTRACT_ID = "orders.created";
  private static final String VERSION = "v1";

  @TempDir
  static Path contractsRoot;

  private static ContractPayloadValidator validator;

  @BeforeAll
  static void writeContract() throws Exception {
    Path contractDir = contractsRoot.resolve(CONTRACT_ID);
    Files.createDirectories(contractDir);
    Files.writeString(
        contractDir.resolve(VERSION + ".json"),
        """
        {
          "$schema": "https://json-schema.org/draft/2020-12/schema",
          "type": "object",
          "additionalProperties": false,
          "properties": {
            "orderId": {"type": "string"},
            "status": {"type": "string", "enum": ["NEW", "PAID"]},
            "customer": {
              "type": "object",
              "properties": {
                "age": {"type": "integer"}
              }
            }
          },
          "required": ["orderId"]
        }
        """);
    validator = new ContractPayloadValidator(contractsRoot.toString(), new ObjectMapper());
  }

  @Test
  void validPayloadPasses() {
    assertDoesNotThrow(() -> validator.validate(CONTRACT_ID, VERSION,
        Map.of("orderId", "o-1", "status", "NEW", "customer", Map.of("age", 42))));
  }

  @Test
  void missingRequiredField() {
    assertEquals(
        "$: required property 'orderId' not found",
        messageFor(Map.of("status", "NEW")));
  }

  @Test
  void wrongTypeInNestedField() {
    assertEquals(
        "$.customer.age: string found, integer expected",
        messageFor(Map.of("orderId", "o-1", "customer", Map.of("age", "forty-two"))));
  }

  @Test
  void extraPropertyNotAllowed() {
    assertEquals(
        "$: property 'unexpected' is not defined in the schema and the schema does not allow additional properties",
        messageFor(Map.of("orderId", "o-1", "unexpected", true)));
  }

  @Test
  void valueNotInEnum() {
    assertEquals(
        "$.status: does not have a value in the enumeration [\"NEW\", \"PAID\"]",
        messageFor(Map.of("orderId", "o-1", "status", "SHIPPED")));
  }

  private static String messageFor(Object payload) {
    return assertThrows(ContractPayloadValidationException.class,
        () -> validator.validate(CONTRACT_ID, VERSION, payload)).getMessage();
  }
}

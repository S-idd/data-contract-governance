package com.ideas.contracts.service;

import static org.junit.jupiter.api.Assertions.assertDoesNotThrow;
import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertFalse;
import static org.junit.jupiter.api.Assertions.assertThrows;
import static org.junit.jupiter.api.Assertions.assertTrue;

import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.extension.ExtendWith;
import org.springframework.boot.test.system.CapturedOutput;
import org.springframework.boot.test.system.OutputCaptureExtension;

@ExtendWith(OutputCaptureExtension.class)
class SecurityConfigTest {

  @Test
  void disabledEvidenceAuthLogsOneLocalDemoWarning(CapturedOutput output) {
    assertTrue(SecurityConfig.warnIfEvidenceAuthDisabled(EvidenceAuthProperties.Mode.DISABLED));
    String all = output.getAll();
    assertTrue(all.contains("WARN"));
    assertTrue(all.contains("local demo only"));
    assertEquals(1, all.split("Evidence auth mode is DISABLED", -1).length - 1);
  }

  @Test
  void enabledEvidenceAuthModesDoNotWarn(CapturedOutput output) {
    assertFalse(SecurityConfig.warnIfEvidenceAuthDisabled(EvidenceAuthProperties.Mode.BASIC));
    assertFalse(SecurityConfig.warnIfEvidenceAuthDisabled(EvidenceAuthProperties.Mode.OIDC));
    assertFalse(output.getAll().contains("Evidence auth mode is DISABLED"));
  }

  @Test
  void sharedProfileRejectsDefaultCredentials() {
    assertThrows(
        IllegalStateException.class,
        () -> SecurityConfig.validateCredentials(true, true, "admin", "change-me"));
  }

  @Test
  void sharedProfileRequiresBothCredentials() {
    assertThrows(
        IllegalStateException.class,
        () -> SecurityConfig.validateCredentials(true, true, "operator", " "));
  }

  @Test
  void localProfileCanKeepDemoDefaults() {
    assertDoesNotThrow(
        () -> SecurityConfig.validateCredentials(true, false, "admin", "change-me"));
  }

  @Test
  void sharedProfileAcceptsExplicitNonDefaultCredentials() {
    assertDoesNotThrow(
        () -> SecurityConfig.validateCredentials(true, true, "operator", "strong-demo-password"));
  }
}

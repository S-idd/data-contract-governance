package com.ideas.contracts.cli;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertFalse;
import static org.junit.jupiter.api.Assertions.assertTrue;

import com.ideas.contracts.core.CompatibilityResult;
import java.io.ByteArrayOutputStream;
import java.io.PrintStream;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.sql.Connection;
import java.sql.DriverManager;
import java.sql.PreparedStatement;
import java.sql.ResultSet;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.UUID;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.io.TempDir;
import picocli.CommandLine;

class CheckCompatCommandTest {
  private static final String STUB_RUN_ID = "11111111-2222-3333-4444-555555555555";

  @TempDir
  Path tempDir;

  @Test
  void sqliteRecordPrintsRunIdRightAfterPersistenceLine() throws Exception {
    Path baseSchema = writeSchema("v1.json");
    Path candidateSchema = writeSchema("v2.json");
    Path dbPath = tempDir.resolve("checks.db");

    CapturedRun run = runCaptured(new CheckCompatCommand(),
        "--base", baseSchema.toString(),
        "--candidate", candidateSchema.toString(),
        "--record-db", dbPath.toString(),
        "--contract-id", "orders.created");

    assertEquals(0, run.exitCode());
    List<String> lines = run.stdout().lines().toList();
    assertEquals(3, lines.size(), run.stdout());
    assertEquals("Schema compatibility: PASS", lines.get(0));
    assertEquals("Persistence: RECORDED", lines.get(1));
    assertTrue(lines.get(2).startsWith("Run id: "), lines.get(2));
    String runId = lines.get(2).substring("Run id: ".length());
    assertEquals(runId, UUID.fromString(runId).toString());

    try (Connection connection = DriverManager.getConnection("jdbc:sqlite:" + dbPath);
        PreparedStatement statement =
            connection.prepareStatement("SELECT contract_id FROM check_runs WHERE run_id = ?")) {
      statement.setString(1, runId);
      try (ResultSet rows = statement.executeQuery()) {
        assertTrue(rows.next(), "recorded run id not found in check_runs");
        assertEquals("orders.created", rows.getString(1));
      }
    }
  }

  @Test
  void jdbcRecordPrintsRunIdReturnedByRecorder() throws Exception {
    Path baseSchema = writeSchema("v1.json");
    Path candidateSchema = writeSchema("v2.json");
    RecordingCheckRunRecorder recorder = new RecordingCheckRunRecorder();
    TestableCheckCompatCommand command = new TestableCheckCompatCommand(Map.of(), recorder);

    CapturedRun run = runCaptured(command,
        "--base", baseSchema.toString(),
        "--candidate", candidateSchema.toString(),
        "--record-jdbc-url", "jdbc:postgresql://localhost:5432/contracts",
        "--contract-id", "orders.created");

    assertEquals(0, run.exitCode());
    assertEquals(
        List.of("Schema compatibility: PASS", "Persistence: RECORDED", "Run id: " + STUB_RUN_ID),
        run.stdout().lines().toList());
  }

  @Test
  void noRunIdLineWhenRecordingIsNotRequested() throws Exception {
    Path baseSchema = writeSchema("v1.json");
    Path candidateSchema = writeSchema("v2.json");

    CapturedRun run = runCaptured(new CheckCompatCommand(),
        "--base", baseSchema.toString(),
        "--candidate", candidateSchema.toString());

    assertEquals(0, run.exitCode());
    assertEquals(List.of("Schema compatibility: PASS"), run.stdout().lines().toList());
    assertFalse(run.stdout().contains("Run id:"));
  }

  private record CapturedRun(int exitCode, String stdout) {}

  private static CapturedRun runCaptured(CheckCompatCommand command, String... args) {
    ByteArrayOutputStream outCapture = new ByteArrayOutputStream();
    PrintStream originalOut = System.out;
    int exitCode;
    try (PrintStream replacementOut = new PrintStream(outCapture, true, StandardCharsets.UTF_8)) {
      System.setOut(replacementOut);
      exitCode = new CommandLine(command).execute(args);
    } finally {
      System.setOut(originalOut);
    }
    return new CapturedRun(exitCode, outCapture.toString(StandardCharsets.UTF_8));
  }

  @Test
  void jdbcRecordUsesEnvCredentialsWhenOptionNamesProvided() throws Exception {
    Path baseSchema = writeSchema("v1.json");
    Path candidateSchema = writeSchema("v2.json");
    RecordingCheckRunRecorder recorder = new RecordingCheckRunRecorder();
    TestableCheckCompatCommand command =
        new TestableCheckCompatCommand(
            Map.of("DB_USER_ENV", "env-user", "DB_PASSWORD_ENV", "env-password"),
            recorder);

    int exitCode = new CommandLine(command).execute(
        "--base",
        baseSchema.toString(),
        "--candidate",
        candidateSchema.toString(),
        "--mode",
        "BACKWARD",
        "--record-jdbc-url",
        "jdbc:postgresql://localhost:5432/contracts",
        "--record-db-user-env",
        "DB_USER_ENV",
        "--record-db-password-env",
        "DB_PASSWORD_ENV",
        "--contract-id",
        "orders.created",
        "--commit-sha",
        "sha-env");

    assertEquals(0, exitCode);
    assertTrue(recorder.invoked);
    assertEquals("env-user", recorder.username);
    assertEquals("env-password", recorder.password);
    assertEquals("orders.created", recorder.contractId);
    assertEquals("sha-env", recorder.commitSha);
  }

  @Test
  void explicitCredentialsOverrideEnvironmentVariableOptions() throws Exception {
    Path baseSchema = writeSchema("v1.json");
    Path candidateSchema = writeSchema("v2.json");
    RecordingCheckRunRecorder recorder = new RecordingCheckRunRecorder();
    TestableCheckCompatCommand command =
        new TestableCheckCompatCommand(
            Map.of("DB_USER_ENV", "env-user", "DB_PASSWORD_ENV", "env-password"),
            recorder);

    int exitCode = new CommandLine(command).execute(
        "--base",
        baseSchema.toString(),
        "--candidate",
        candidateSchema.toString(),
        "--mode",
        "BACKWARD",
        "--record-jdbc-url",
        "jdbc:postgresql://localhost:5432/contracts",
        "--record-db-user",
        "direct-user",
        "--record-db-password",
        "direct-password",
        "--record-db-user-env",
        "DB_USER_ENV",
        "--record-db-password-env",
        "DB_PASSWORD_ENV",
        "--contract-id",
        "orders.created");

    assertEquals(0, exitCode);
    assertTrue(recorder.invoked);
    assertEquals("direct-user", recorder.username);
    assertEquals("direct-password", recorder.password);
  }

  @Test
  void missingEnvCredentialReturnsExitCodeTwoWithClearMessage() throws Exception {
    Path baseSchema = writeSchema("v1.json");
    Path candidateSchema = writeSchema("v2.json");
    RecordingCheckRunRecorder recorder = new RecordingCheckRunRecorder();
    TestableCheckCompatCommand command = new TestableCheckCompatCommand(Map.of(), recorder);

    ByteArrayOutputStream errCapture = new ByteArrayOutputStream();
    PrintStream originalErr = System.err;
    int exitCode;
    try (PrintStream replacementErr = new PrintStream(errCapture, true, StandardCharsets.UTF_8)) {
      System.setErr(replacementErr);
      exitCode = new CommandLine(command).execute(
          "--base",
          baseSchema.toString(),
          "--candidate",
          candidateSchema.toString(),
          "--mode",
          "BACKWARD",
          "--record-jdbc-url",
          "jdbc:postgresql://localhost:5432/contracts",
          "--record-db-password-env",
          "MISSING_DB_PASSWORD",
          "--contract-id",
          "orders.created");
    } finally {
      System.setErr(originalErr);
    }

    assertEquals(2, exitCode);
    assertTrue(!recorder.invoked);
    assertTrue(
        errCapture.toString(StandardCharsets.UTF_8)
            .contains("Environment variable 'MISSING_DB_PASSWORD' configured via --record-db-password-env is not set or blank."));
  }

  private Path writeSchema(String fileName) throws Exception {
    Path path = tempDir.resolve(fileName);
    Files.writeString(path, """
        {
          "type": "object",
          "properties": {
            "orderId": {"type": "string"}
          }
        }
        """);
    return path;
  }

  private static final class RecordingCheckRunRecorder extends CheckRunRecorder {
    private boolean invoked;
    private String username;
    private String password;
    private String contractId;
    private String commitSha;

    @Override
    public String record(
        String jdbcUrl,
        String username,
        String password,
        String contractId,
        String baseVersion,
        String candidateVersion,
        CompatibilityResult result,
        String commitSha,
        com.ideas.contracts.core.CompatibilityMode mode) {
      this.invoked = true;
      this.username = username;
      this.password = password;
      this.contractId = contractId;
      this.commitSha = commitSha;
      return STUB_RUN_ID;
    }
  }

  private static final class TestableCheckCompatCommand extends CheckCompatCommand {
    private final Map<String, String> environment;
    private final RecordingCheckRunRecorder recorder;

    private TestableCheckCompatCommand(
        Map<String, String> environment,
        RecordingCheckRunRecorder recorder) {
      this.environment = new HashMap<>(environment);
      this.recorder = recorder;
    }

    @Override
    protected CheckRunRecorder createRecorder() {
      return recorder;
    }

    @Override
    protected String readEnvironmentVariable(String key) {
      return environment.get(key);
    }
  }
}

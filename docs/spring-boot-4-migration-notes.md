# Spring Boot 4 migration notes

Status: **not planned for the current demo project.** These notes cover Dependabot PR #35
(`spring.boot.version` 3.5.15 to 4.1.1) and PR #24 (`tomcat.version` 10.1.59 to 11.0.26).
Keep both PRs open as reminders. Do not merge either one by itself.

Written on 2026-12-06 against `main` at 554639c.

## Why neither PR can merge as-is

- **#35 (Boot 4.1.1)** fails `build-and-test` at compile time in `contract-service`:
  `org.springframework.boot.actuate.health` no longer exists, so
  `CheckStoreHealthIndicator` cannot find `Health` or `HealthIndicator`. That is only the first
  error. The compiler stops at the first module that fails.
- **#24 (Tomcat 11.0.26)** builds and tests green, but only by accident. Tomcat 11 is
  Jakarta EE 11 / Servlet 6.1. Spring Boot 3.5 and Spring Framework 6.2 target Jakarta EE 10 /
  Servlet 6.0 and Tomcat 10.1. Running Boot 3.5 on Tomcat 11 is an unsupported mix. Tomcat 11
  belongs with the Boot 4 upgrade, which manages it for us.
- The root `pom.xml` also pins `spring-framework.version` 6.2.19, `spring-security.version`
  6.5.11, `jackson-bom.version` 2.22.x, `tomcat.version`, `thymeleaf.version` and
  `logback.version` for CVE fixes. Bumping only `spring.boot.version` (what #35 does) leaves
  Spring 6.2 / Security 6.5 / Jackson 2 pinned under Boot 4. Every one of those pins has to be
  removed or moved forward in the same change.

## What breaks

### 1. Jackson 3 (largest change)

Boot 4 prefers Jackson 3. Packages and group ids move from `com.fasterxml.jackson` to
`tools.jackson`. `jackson-annotations` keeps `com.fasterxml.jackson.annotation`.

DCG usage today (main sources and tests, `examples/` included): 49 Java files import
`com.fasterxml.jackson`, 32 of them in `contract-service`.

| Module | Files |
|---|---|
| contract-service | 32 |
| contract-cli | 6 |
| contract-validation-spring-boot-starter | 3 |
| contract-core | 2 |
| contract-sdk, contract-build-support | 1 each |
| examples/* | 4 |

Most of it is `ObjectMapper` (36 imports), `JsonNode` (30) and `YAMLMapper` (7). Jackson 3
also changes behaviour, not only package names: checked `JsonProcessingException` becomes the
unchecked `JacksonException`, `ObjectMapper` is immutable and built via `JsonMapper.builder()`,
and some defaults change. Boot now auto-configures a `JsonMapper` bean, and an `ObjectMapper`
bean no longer replaces it.

Options:

- **Full move to Jackson 3** (recommended end state).
- **Bridge:** `spring-boot-jackson2` keeps Jackson 2 auto-configuration, with properties under
  `spring.jackson2.*`. The Boot guide ships this module deprecated and says it will be removed
  in a later 4.x release. Use it only to split the migration into two PRs.

Related: issue #26 (networknt json-schema-validator 3.x) depends on Jackson 3. networknt 2.x
stays on Jackson 2, 3.x moves to `tools.jackson`. It fits best into the same project as this
migration.

`contract-core` and `contract-cli` do not use Spring. They could stay on Jackson 2 for a while,
but one Jackson line across the reactor is simpler to scan and ship.

### 2. Spring Security 7

`contract-service/.../SecurityConfig.java` builds the filter chain (HTTP Basic, OAuth2 resource
server JWT, `PathPatternRequestMatcher`, `DelegatingAuthenticationEntryPoint`).
`EvidenceAuthorizationService`, `AuditLogSupport` and `CheckController` also use Security types.

- Spring Security 6.5 is the "preparation" release for 7. The code already uses the lambda DSL
  and `PathPatternRequestMatcher`, which are the 7.x styles, so this should be small.
- Check every deprecation warning against Security 6.5 first. Any API deprecated in 6.x is a
  candidate for removal in 7. In particular check the `DelegatingAuthenticationEntryPoint`
  constructor used in `SecurityConfig` (line ~139); 7.x favours a builder.
- Jackson 2 `SecurityJackson2Modules` becomes `SecurityJacksonModules` (Jackson 3), if we ever
  serialize Security types (we do not today).
- Re-run `EvidenceOidcImportIntegrationTest` and the auth-mode tests (DISABLED / BASIC / JWT).

### 3. Modular starters, moved packages and property renames

Boot 4 splits auto-configuration into focused modules. Known hits for DCG:

| Today | Boot 4 |
|---|---|
| `spring-boot-starter-web` | `spring-boot-starter-webmvc` (old name kept but deprecated) |
| `spring-boot-starter-oauth2-resource-server` | `spring-boot-starter-security-oauth2-resource-server` |
| `spring-boot-starter-test` | per-technology test starters, e.g. `spring-boot-starter-webmvc-test`, `spring-boot-starter-security-test` |
| `org.springframework.boot.actuate.health.{Health,HealthIndicator}` | moved to the new `spring-boot-health` module (compile error seen in #35's CI) |
| `org.springframework.boot.test.autoconfigure.web.servlet.AutoConfigureMockMvc` (19 tests) | moved with the webmvc test module; `@SpringBootTest` no longer gives MockMvc without it |

- `spring-boot-starter-classic` / `spring-boot-starter-test-classic` bring back the old
  all-in-one layout. They are a valid first step to get to green, then remove them later.
- Properties: DCG sets very few `spring.*` / `management.*` keys
  (`management.endpoint.health.show-details`, `management.endpoints.web.exposure.include`,
  `management.metrics.tags.application`, `management.prometheus.metrics.export.enabled`).
  None of them are in the migration guide's rename list. Liveness and readiness probes are now
  on by default. Run once with `spring-boot-properties-migrator` (runtime scope) to confirm,
  then remove it.
- Flyway is driven directly by `CheckRunStore` and `CheckRunRecorder`, not by Boot's Flyway
  auto-configuration, so the Flyway starter split does not affect us.
- Third-party: `springdoc-openapi-starter-webmvc-ui` needs its Boot 4 compatible major.
  `thymeleaf-extras-springsecurity` needs its Security 7 artifact.
- `org.springframework.lang.Nullable` moves to JSpecify (`org.jspecify.annotations.Nullable`).

### 4. Tomcat 11 (PR #24)

- Boot 4 is Jakarta EE 11 / Servlet 6.1 and manages Tomcat 11. Delete the `tomcat.version`
  override, or move it to an 11.0.x patch, as part of the Boot 4 PR. Then close #24.
- DCG has no custom `TomcatServletWebServerFactory` code, so no Java changes are expected.
- Re-check the Docker images (`docker/contract-service.Dockerfile`) and the smoke test
  (`scripts/ci/smoke-images.sh`).

## Security note: CVE-2026-47884

[CVE-2026-47884](https://spring.io/security/cve-2026-47884) is a path-limitation issue in
`spring-webmvc` `XsltView` (SSRF / RCE when an app renders `XsltView` from a `/**` mapping
without an explicit view name). Affected: Spring Framework 6.2.0 to 6.2.19 and 7.0.0 to 7.0.8.

- DCG pins Spring Framework **6.2.19**, which is in the affected range. 6.2.19 is the last
  open-source 6.2.x on Maven Central, so there is no OSS 6.2 fix to move to.
- DCG **does not use `XsltView`** (no reference in the code; views are Thymeleaf and
  JSON). So it is not exploitable here, but scanners will keep reporting it.
- Boot 4.1.x brings Spring Framework 7.0.9+, which fixes it. The Boot 4 migration closes the
  finding.

## Rough effort

| Work | Estimate |
|---|---|
| Starters, moved packages, test annotations, get to compile (classic starters first) | 0.5 to 1 day |
| Jackson 3 across 49 files + behaviour checks (exceptions, immutability, defaults) | 2 to 3 days |
| Spring Security 7 + auth-mode tests | 0.5 to 1 day |
| networknt 3.x in the starter (issue #26) | 0.5 day |
| springdoc, Thymeleaf extras, removal of CVE pins, OSV / SBOM / dependency review | 0.5 day |
| IEMS: it uses `contract-validation-spring-boot-starter` on Boot 3.2. A Boot 4 starter forces IEMS to Boot 4 as well | 1 to 2 days (separate repo) |
| Docker images, compose, demo re-test on arm64 + amd64 | 0.5 day |
| **Total** | **about 5 to 8 working days** |

The IEMS row is the deciding factor: DCG's starter is consumed by IEMS, so DCG cannot move to
Boot 4 alone without breaking the demo app. That is why it is out of scope for the current
10-day demo project.

## Recommendation

- Keep #35 and #24 open as reminders. Do not merge them.
- Do the migration as one deliberate project after the demo: upgrade to the latest 3.5.x
  first, then Boot 4.1.x + Spring 7 + Security 7 + Tomcat 11 + Jackson 3 (+ networknt 3.x)
  together, then IEMS.
- Until then, the CVE-2026-47884 finding can be documented as "not affected: XsltView not
  used".

## References

- [Spring Boot 4.0 Migration Guide](https://github.com/spring-projects/spring-boot/wiki/Spring-Boot-4.0-Migration-Guide)
- [Spring Security 7.0 migration](https://docs.spring.io/spring-security/reference/7.0/migration/)
- [Introducing Jackson 3 support in Spring](https://spring.io/blog/2025/10/07/introducing-jackson-3-support-in-spring/)
- [CVE-2026-47884 advisory](https://spring.io/security/cve-2026-47884)

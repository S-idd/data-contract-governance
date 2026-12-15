# syntax=docker/dockerfile:1.7
FROM maven:3.9.9-eclipse-temurin-21 AS build
WORKDIR /workspace

COPY pom.xml pom.xml
COPY contract-core/pom.xml contract-core/pom.xml
COPY contract-cli/pom.xml contract-cli/pom.xml
COPY contract-service/pom.xml contract-service/pom.xml
COPY contract-validation-spring-boot-starter/pom.xml contract-validation-spring-boot-starter/pom.xml
COPY contract-sdk/pom.xml contract-sdk/pom.xml
COPY contract-build-support/pom.xml contract-build-support/pom.xml
COPY contract-maven-plugin/pom.xml contract-maven-plugin/pom.xml
COPY contract-gradle-plugin/pom.xml contract-gradle-plugin/pom.xml
COPY examples/dcg-spring-boot-realworld-demo/pom.xml examples/dcg-spring-boot-realworld-demo/pom.xml
COPY examples/spring-boot-realworld-demo/pom.xml examples/spring-boot-realworld-demo/pom.xml

# Step 1: resolve every dependency and plugin needed to package contract-service, from the poms only.
# This runs the same `package` as step 2, but with no sources yet: Maven resolves the real
# dependency graph (dependencyManagement included) and loads every plugin bound to the lifecycle.
# dependency:go-offline is not enough here: it resolves transitive versions without our
# dependencyManagement (for example jackson 2.15.2 from flyway instead of the managed 2.22.x),
# so the offline package in step 2 failed. The repository lives in the image layer (no cache
# mount), so this layer is reused from the buildx layer cache (GHA cache in CI) until a pom.xml
# changes, and step 2 downloads nothing.
# MAVEN_MIRROR_URL: where `central` resolves from. Default: Google's Maven Central mirror, which
# does not rate-limit shared CI runners the way repo.maven.apache.org does (HTTP 429). Build with
# --build-arg MAVEN_MIRROR_URL= to resolve from Maven Central directly.
ARG MAVEN_MIRROR_URL=https://maven-central.storage-download.googleapis.com/maven2/
COPY scripts/ci/write-maven-settings.sh /usr/local/bin/write-maven-settings.sh
ENV MAVEN_REPO=/opt/maven-repo
ENV MAVEN_SETTINGS=/opt/maven-settings.xml
RUN set -eux; \
    sh /usr/local/bin/write-maven-settings.sh "$MAVEN_MIRROR_URL" "$MAVEN_SETTINGS"; \
    for attempt in 1 2 3; do \
      mvn \
        --batch-mode \
        --settings "$MAVEN_SETTINGS" \
        -Dmaven.repo.local="$MAVEN_REPO" \
        -pl contract-service \
        -am \
        -Dmaven.wagon.http.retryHandler.count=5 \
        -Dmaven.wagon.http.retryHandler.requestSentEnabled=true \
        -Daether.connector.http.retryHandler.count=5 \
        -DskipTests \
        -Dspring-boot.repackage.skip=true \
        package \
        && break; \
      if [ "$attempt" -eq 3 ]; then \
        echo "Maven dependency resolution failed after ${attempt} attempts"; \
        exit 1; \
      fi; \
      if [ "$attempt" -eq 1 ]; then wait_seconds=15; else wait_seconds=45; fi; \
      echo "Retrying Maven dependency resolution (attempt $((attempt + 1)) of 3) in ${wait_seconds}s after transient failure..."; \
      sleep "$wait_seconds"; \
    done; \
    find . -name target -type d -prune -exec rm -rf {} +

# Step 2: copy the sources and package offline.
COPY contract-core/src contract-core/src
COPY contract-service/src contract-service/src
COPY contracts contracts

RUN mvn \
      --batch-mode \
      --offline \
      --settings "$MAVEN_SETTINGS" \
      -Dmaven.repo.local="$MAVEN_REPO" \
      -pl contract-service \
      -am \
      -DskipTests \
      package

FROM eclipse-temurin:21-jre-jammy

RUN apt-get update \
    && apt-get install -y --no-install-recommends curl \
    && rm -rf /var/lib/apt/lists/*

RUN groupadd --system dcg && useradd --system --gid dcg --create-home dcg
WORKDIR /app

COPY --from=build /workspace/contract-service/target/contract-service-4.0.0-rc.1.jar /app/contract-service.jar
COPY --from=build /workspace/contracts /app/contracts

RUN mkdir -p /var/lib/dcg \
    && chown -R dcg:dcg /app /var/lib/dcg

USER dcg
EXPOSE 8080

ENV JAVA_OPTS=""
ENV SPRING_PROFILES_ACTIVE=prod
ENV CONTRACTS_ROOT=/app/contracts

HEALTHCHECK --interval=30s --timeout=5s --start-period=40s --retries=5 \
  CMD curl -fsS http://127.0.0.1:8080/actuator/health || exit 1

ENTRYPOINT ["sh", "-c", "java $JAVA_OPTS -jar /app/contract-service.jar"]

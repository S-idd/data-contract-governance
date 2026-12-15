# syntax=docker/dockerfile:1.7
# DCG contract CLI image. Mount the contracts to check under /work, for example:
#   docker run --rm -v "$PWD/contracts:/work/contracts:ro" dcg/contract-cli:local \
#     check-compat --base contracts/orders.created/v1.json \
#     --candidate contracts/orders.created/v2.json --mode BACKWARD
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

# Step 1: resolve every dependency and plugin needed to package contract-cli, from the poms only.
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
        -pl contract-cli \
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
COPY contract-cli/src contract-cli/src

RUN mvn \
      --batch-mode \
      --offline \
      --settings "$MAVEN_SETTINGS" \
      -Dmaven.repo.local="$MAVEN_REPO" \
      -pl contract-cli \
      -am \
      -DskipTests \
      package

FROM eclipse-temurin:21-jre-jammy

RUN groupadd --system dcg && useradd --system --gid dcg --create-home dcg

COPY --from=build /workspace/contract-cli/target/contract-cli-4.0.0-rc.1-all.jar /app/contract-cli.jar

RUN mkdir -p /work && chown dcg:dcg /work

USER dcg
WORKDIR /work

ENTRYPOINT ["java", "-jar", "/app/contract-cli.jar"]

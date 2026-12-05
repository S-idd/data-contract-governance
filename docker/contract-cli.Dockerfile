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

COPY contract-core/src contract-core/src
COPY contract-cli/src contract-cli/src

RUN --mount=type=cache,target=/root/.m2 set -eux; \
    for attempt in 1 2 3; do \
      mvn \
        --batch-mode \
        -pl contract-cli \
        -am \
        -DskipTests \
        -Dmaven.wagon.http.retryHandler.count=5 \
        -Dmaven.wagon.http.retryHandler.requestSentEnabled=true \
        -Daether.connector.http.retryHandler.count=5 \
        package && break; \
      if [ "$attempt" -eq 3 ]; then \
        echo "Maven package failed after ${attempt} attempts"; \
        exit 1; \
      fi; \
      if [ "$attempt" -eq 1 ]; then wait_seconds=15; else wait_seconds=45; fi; \
      echo "Retrying Maven package (attempt $((attempt + 1)) of 3) in ${wait_seconds}s after transient failure..."; \
      sleep "$wait_seconds"; \
    done

FROM eclipse-temurin:21-jre-jammy

RUN groupadd --system dcg && useradd --system --gid dcg --create-home dcg

COPY --from=build /workspace/contract-cli/target/contract-cli-4.0.0-rc.1-all.jar /app/contract-cli.jar

RUN mkdir -p /work && chown dcg:dcg /work

USER dcg
WORKDIR /work

ENTRYPOINT ["java", "-jar", "/app/contract-cli.jar"]

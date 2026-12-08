# language: Dockerfile, target: java-javalin
FROM maven:3.9-eclipse-temurin-21 AS build
WORKDIR /src

COPY pom.xml ./
# A cache mount keeps downloaded artifacts between attempts: the module proxy
# sometimes cuts a transfer short, and without the cache every retry starts
# from an empty local repository and can fail on a different artifact.
RUN --mount=type=cache,target=/root/.m2 mvn -B -q -DskipTests \
        -Dmaven.wagon.http.retryHandler.count=5 \
        -Dmaven.wagon.http.retryHandler.requestSentEnabled=true \
        dependency:resolve

COPY src ./src
RUN --mount=type=cache,target=/root/.m2 mvn -B -q -DskipTests package

FROM eclipse-temurin:21-jre
WORKDIR /app
COPY --from=build /src/target/app.jar ./app.jar

ENV PORT=8080
EXPOSE 8080

ENTRYPOINT ["sh", "-c", "exec java -XX:MaxRAMPercentage=75 -XX:+UseG1GC -jar app.jar"]

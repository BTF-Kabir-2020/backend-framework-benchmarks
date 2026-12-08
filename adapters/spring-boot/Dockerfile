# language: Dockerfile, target: java-springboot
#
# *Two stages so the runtime image carries no Maven, no sources and no JDK.
#  The dependency layer is only reused when pom.xml changes, which keeps a
#  rebuild of the controller from re-downloading the world.*
FROM maven:3.9-eclipse-temurin-21 AS build
WORKDIR /src

COPY pom.xml ./
RUN mvn -B -q -DskipTests dependency:resolve

COPY src ./src
RUN mvn -B -q -DskipTests package

FROM eclipse-temurin:21-jre
WORKDIR /app
COPY --from=build /src/target/spring-boot-adapter-1.0.0.jar ./app.jar

ENV PORT=8080
EXPOSE 8080

ENTRYPOINT ["sh", "-c", "exec java -XX:MaxRAMPercentage=75 -XX:+UseG1GC -Djava.security.egd=file:/dev/./urandom -jar app.jar"]

# Serveri i gatshëm: programi është ndërtuar tashmë, prandaj në kompjuterin tuaj nuk shkarkohet dhe nuk ndërtohet asgjë e madhe.
FROM eclipse-temurin:21-jre
ARG TARGETARCH
# /historia i takon programit edhe kur bosh: vëllimi i Docker-it e merr pronësinë nga këtu.
RUN useradd --system --uid 10001 app && install -d -o app -m 700 /historia
WORKDIR /app
COPY server/marketetos.jar app.jar
# Biblioteka që lexon foto; /tmp nuk lejon programe, prandaj rri veçmas.
COPY server/native/${TARGETARCH} native
ENV JAVA_OPTS="-XX:MaxRAMPercentage=70"
USER app
EXPOSE 8080
ENTRYPOINT ["sh", "-c", "exec java $JAVA_OPTS -Donnxruntime.native.path=/app/native -jar app.jar"]

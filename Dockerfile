FROM maven:3.9-eclipse-temurin-21 AS server
WORKDIR /srv
COPY backend/pom.xml ./
RUN mvn -q dependency:go-offline
# Nga biblioteka që lexon foto mbahet vetëm pjesa për këtë procesor: 20 MB në vend të 140. /tmp nuk lejon programe, prandaj del veçmas te /srv/native.
RUN jar=$(ls /root/.m2/repository/com/microsoft/onnxruntime/onnxruntime/*/onnxruntime-*.jar) && arch=$(uname -m | sed 's/x86_64/linux-x64/;s/^aarch64/linux-aarch64/') \
  && mkdir /ort && cd /ort && jar xf "$jar" && mv "ai/onnxruntime/native/$arch" /srv/native && rm -rf ai/onnxruntime/native && jar cf "$jar" .
COPY backend/src ./src
COPY app/assets/ocr /app/assets/ocr
RUN mvn -q -DskipTests package

FROM eclipse-temurin:21-jre
# /historia i takon programit edhe kur bosh: vëllimi i Docker-it e merr pronësinë nga këtu.
RUN useradd --system --uid 10001 app && install -d -o app -m 700 /historia
WORKDIR /app
COPY --from=server /srv/target/marketetos.jar app.jar
COPY --from=server /srv/native native
ENV JAVA_OPTS="-XX:MaxRAMPercentage=70"
USER app
EXPOSE 8080
ENTRYPOINT ["sh", "-c", "exec java $JAVA_OPTS -Donnxruntime.native.path=/app/native -jar app.jar"]

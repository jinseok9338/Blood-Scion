# The server built from this checkout, run as an unprivileged user on the volume /data.
# Blood ships an x86_64 Linux toolchain only, so the image is linux/amd64 on every host.
FROM --platform=linux/amd64 ubuntu:24.04 AS build
RUN apt-get update && apt-get install -y --no-install-recommends ca-certificates clang curl git lld && rm -rf /var/lib/apt/lists/*
WORKDIR /src
COPY scripts/install-blood.sh scripts/
RUN ./scripts/install-blood.sh
COPY . .
RUN /root/.blood/bin/blood build scion_server.main --release -o /scion

FROM --platform=linux/amd64 ubuntu:24.04
RUN apt-get update && apt-get install -y --no-install-recommends ca-certificates curl && rm -rf /var/lib/apt/lists/* \
 && useradd --system --uid 10001 --home-dir /data scion && mkdir /data && chown scion /data
COPY --from=build /scion /usr/local/bin/scion
USER scion
VOLUME /data
EXPOSE 8080
HEALTHCHECK CMD curl -fsS http://127.0.0.1:8080/health || exit 1
ENTRYPOINT ["scion", "/data", "8080"]

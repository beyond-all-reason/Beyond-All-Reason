FROM ubuntu:24.04@sha256:562111b88caa79c71391c0c4d3c2114a7d5c35915c20561fd893cb1e07929e6b

WORKDIR /bar

ENV BAR_ROOT=/bar
ENV BAR_CONFIG_JSON=./config.json
ENV BAR_CONFIG_ENV=./config.env
ENV BAR_STARTSCRIPT=startscript.txt

ARG CUSTOM_ENGINE_URL=""
# Map names separated by "|".
ARG MAPS="Supreme Isthmus v2.1"

# spring-headless links libsdl2, maybe remove once the engine patches up.
# Without recommends, curl and pr-downloader need ca-certificates listed to verify HTTPS.
RUN apt-get -o Acquire::Retries=5 update && \
    apt-get -o Acquire::Retries=5 install -y --no-install-recommends ca-certificates curl jq p7zip-full libsdl2-2.0-0 && \
    rm -rf /var/lib/apt/lists/*

RUN mkdir -p maps games engine

ADD https://launcher-config.beyondallreason.dev/config.json $BAR_CONFIG_JSON

COPY --chmod=755 ./parse-config.sh .
RUN ./parse-config.sh

COPY --chmod=755 ./download-engine.sh .
RUN export $(cat $BAR_CONFIG_ENV | xargs) && \
    if [ -n "$CUSTOM_ENGINE_URL" ]; then export ENGINE_URL="$CUSTOM_ENGINE_URL"; fi && \
    ./download-engine.sh

COPY --chmod=755 ./download-maps.sh .
RUN export $(cat $BAR_CONFIG_ENV | xargs) && ./download-maps.sh "$MAPS"

COPY ./startscript.txt .
COPY ./springsettings.cfg .
COPY --chmod=755 ./start.sh .

ENTRYPOINT ./start.sh /bar /bar/$BAR_STARTSCRIPT

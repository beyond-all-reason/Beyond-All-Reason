# The same base image as tools/headless_testing/.
FROM ubuntu:24.04@sha256:562111b88caa79c71391c0c4d3c2114a7d5c35915c20561fd893cb1e07929e6b AS base
# Lux compiles the C rocks among the test dependencies.
RUN apt-get -o Acquire::Retries=5 update && \
    apt-get -o Acquire::Retries=5 install -y --no-install-recommends \
      build-essential ca-certificates curl git pkg-config python3 && \
    rm -rf /var/lib/apt/lists/*

# Runs CI's own steps. They need 7z and sudo, which GitHub's runners have. run_ci_step.py needs python3-yaml.
FROM base AS ci
RUN apt-get -o Acquire::Retries=5 update && \
    apt-get -o Acquire::Retries=5 install -y --no-install-recommends p7zip-full python3-yaml sudo
# The steps install recoil-lua under HOME, and its files name that path, so it has to be one that every user can read.
ENV HOME=/opt RUNNER_TEMP=/tmp GITHUB_ENV=/dev/null GITHUB_PATH=/dev/null
COPY --from=github workflows/test_unit.yml recoil-lua/ENGINE /ci/
COPY run_ci_step.py /ci/
RUN ENGINE=$(tr -d '\r' < /ci/ENGINE) python3 /ci/run_ci_step.py "Build recoil-lua"
# Checks that the numbers are float32.
RUN python3 /ci/run_ci_step.py "Install recoil-lua"
RUN python3 /ci/run_ci_step.py "Install Lux"

FROM base
COPY --from=ci /opt/.cache/recoil-lua /opt/.cache/recoil-lua
COPY --from=ci /usr/local/bin/lx /usr/local/bin/lx
ENV PATH=/opt/.cache/recoil-lua/bin:$PATH PKG_CONFIG_PATH=/opt/.cache/recoil-lua/lib/pkgconfig
COPY --chmod=644 run_tests.py /
# Lux does not run as root.
USER ubuntu
ENTRYPOINT ["python3", "/run_tests.py"]

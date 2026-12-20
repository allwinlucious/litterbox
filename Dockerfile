# Test image: runs the unit tests and shellcheck on Linux.
FROM ubuntu:24.04
RUN apt-get update && apt-get install -y --no-install-recommends \
      bash jq python3 shellcheck util-linux procps git ca-certificates \
    && rm -rf /var/lib/apt/lists/*
WORKDIR /src

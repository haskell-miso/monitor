FROM ubuntu:24.04
RUN apt-get update && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
      libepoxy0 libglib2.0-0t64 libexpat1 libcurl3t64-gnutls ca-certificates fontconfig fonts-dejavu-core fonts-inter fonts-jetbrains-mono \
    && rm -rf /var/lib/apt/lists/*

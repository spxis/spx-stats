# python:3.15-slim, pinned by digest (the multi-platform index, checked 2026-12-24; Debian trixie). Change it on purpose, not by a rebuild.
FROM python:3.15-slim@sha256:0f67aa500f18586fe4e9bb124c4431661e28e5254fddab76027fc8b8fc751b8a

RUN apt-get update \
 && apt-get install -y --no-install-recommends postgresql-client git ca-certificates tzdata \
 && rm -rf /var/lib/apt/lists/*

COPY entry.sh /usr/local/bin/entry.sh

ENV HARVEST_REPO=/work/repo \
    HARVEST_DATA=/data \
    TZ=America/Toronto \
    PYTHONUNBUFFERED=1

WORKDIR /work
CMD ["bash", "/usr/local/bin/entry.sh"]

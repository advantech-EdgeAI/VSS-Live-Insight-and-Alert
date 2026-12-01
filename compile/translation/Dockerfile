# Translation service with the Python sources compiled to native extensions
# (Cython). Same approach as compile/insight: built from the already-built
# source image, final stage is a single layer without any .py source.
#
#   docker build -f compile/translation/Dockerfile -t vss-live-insight-translation:compiled <translation repo dir>
ARG BASE=vss-live-insight-translation:latest

FROM ${BASE} AS builder
USER root
RUN apt-get update \
    && apt-get install -y --no-install-recommends gcc libc6-dev \
    && python -m pip install --no-cache-dir "cython>=3.1,<4" setuptools
WORKDIR /build
COPY app.py translator.py model_config.py prepare_models.py ./
RUN cythonize -3 -i -j 4 \
      -X annotation_typing=False -X binding=True -X embedsignature=False \
      app.py translator.py model_config.py prepare_models.py \
    && strip --strip-unneeded *.so \
    && ls -la *.so

FROM ${BASE} AS clean
USER root
RUN rm -f /app/app.py /app/translator.py /app/model_config.py /app/prepare_models.py /app/requirements.txt \
    && find /app -name __pycache__ -prune -exec rm -rf {} +
COPY --from=builder --chown=app:app /build/*.so /app/
# prepare_models was run as a script; a compiled module has no __main__ block.
RUN printf '%s\n' '#!/bin/sh' 'set -eu' \
      'python -c "import prepare_models as p; [p.prepare(t) for t in p.MODEL_SPECS]"' \
      'exec uvicorn app:app --host 0.0.0.0 --port 8090 --workers 1' > /app/entrypoint.sh \
    && chown app:app /app/entrypoint.sh && chmod 755 /app/entrypoint.sh

# Re-root onto scratch so no lower layer still carries the .py files.
FROM scratch
COPY --from=clean / /
LABEL com.advantech.vss.build="cython" \
      com.advantech.vss.source-removed="true"
ENV PATH=/usr/local/bin:/usr/local/sbin:/usr/sbin:/usr/bin:/sbin:/bin \
    LANG=C.UTF-8 \
    PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1 \
    MODEL_ROOT=/models
WORKDIR /app
USER app
EXPOSE 8090
HEALTHCHECK --interval=15s --timeout=5s --start-period=300s --retries=4 \
    CMD python -c "import urllib.request; urllib.request.urlopen('http://127.0.0.1:8090/health/ready', timeout=3)"
ENTRYPOINT ["/app/entrypoint.sh"]

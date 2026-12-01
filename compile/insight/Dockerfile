# Live Insight with the Python sources compiled to native extensions (Cython).
# Built from the already-built source image so no runtime dependency is
# re-downloaded; the final stage is a single layer without any .py source.
#
#   docker build -f compile/insight/Dockerfile -t vss-live-insight-app:compiled <insight repo dir>
ARG BASE=vss-live-insight-app:latest

FROM ${BASE} AS builder
USER root
RUN apt-get update \
    && apt-get install -y --no-install-recommends gcc libc6-dev \
    && python -m pip install --no-cache-dir "cython>=3.1,<4" setuptools
WORKDIR /build
COPY app.py kafka_caption_consumer.py ./
# annotation_typing=False: keep Python semantics (no C ints/floats from type hints)
# binding=True: keep real function objects so FastAPI/pydantic can introspect them
RUN cythonize -3 -i -j 4 \
      -X annotation_typing=False -X binding=True -X embedsignature=False \
      app.py kafka_caption_consumer.py \
    && strip --strip-unneeded *.so \
    && ls -la *.so

FROM ${BASE} AS clean
USER root
# protos/nv_pb2.py is protoc output for NVIDIA's public nv.proto schema; it
# cannot be Cython-compiled (names are injected via globals()) and holds no IP.
RUN rm -f /app/app.py /app/kafka_caption_consumer.py \
    && find / -xdev -name __pycache__ -path '/app/*' -prune -exec rm -rf {} + \
    && rm -rf /app/requirements.txt
COPY --from=builder --chown=app:app /build/*.so /app/

# Re-root onto scratch so no lower layer still carries the .py files.
FROM scratch
COPY --from=clean / /
LABEL com.advantech.vss.build="cython" \
      com.advantech.vss.source-removed="true"
ENV PATH=/usr/local/bin:/usr/local/sbin:/usr/sbin:/usr/bin:/sbin:/bin \
    LANG=C.UTF-8 \
    PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1
WORKDIR /app
USER app
EXPOSE 8088
CMD ["python", "-m", "uvicorn", "app:app", "--host", "0.0.0.0", "--port", "8088"]

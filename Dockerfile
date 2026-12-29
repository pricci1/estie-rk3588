# A tag or a digest reference. CI passes the exact ARM64 digest.
ARG STORYTELLER_IMAGE=registry.gitlab.com/storyteller-platform/storyteller:web-v3.0.0-beta

# Converts the ONNX model. On x86_64 it needs no NPU; on ARM64 it does.
FROM python:3.12-slim-bookworm AS compiler
WORKDIR /build
RUN apt-get update && apt-get install -y --no-install-recommends libgl1 libglib2.0-0
# PyPI's x86_64 torch pulls gigabytes of CUDA libraries that conversion never uses.
RUN if [ "$(uname -m)" = x86_64 ]; then export PIP_EXTRA_INDEX_URL=https://download.pytorch.org/whl/cpu; fi; \
    pip install --no-cache-dir rknn-toolkit2==2.5.0 'setuptools<80.1.0'
COPY convert.py .
WORKDIR /output
CMD ["python", "/build/convert.py"]

FROM python:3.12-slim-bookworm AS encoder
WORKDIR /build
RUN apt-get update && apt-get install -y --no-install-recommends gcc libc6-dev
ARG SDK=https://raw.githubusercontent.com/airockchip/rknn-toolkit2/2c723177a94fac65cbc036d722907ddbc91980cf/rknpu2/runtime/Linux/librknn_api
ADD --checksum=sha256:2d4160cd868efd7b83a72587e411c16d6972da5876e067bd73665cea778ce666 ${SDK}/include/rknn_api.h rknn_api.h
ADD --checksum=sha256:4b6cc575bedf8952b13db4b1190fa3b3d2ac213f00be774ff6ccd19d651970c0 ${SDK}/aarch64/librknnrt.so librknnrt.so
COPY encoder.c .
RUN chmod 644 librknnrt.so && gcc -O2 -Wall encoder.c -L. -lrknnrt -Wl,-rpath,'$ORIGIN' -o encoder

FROM ${STORYTELLER_IMAGE}
# Links a pushed GHCR package to this repository.
LABEL org.opencontainers.image.source=https://github.com/pricci1/storyteller-rk3588
RUN --mount=type=bind,source=patch.mjs,target=/tmp/patch.mjs node /tmp/patch.mjs
COPY --from=encoder /build/encoder /build/librknnrt.so /opt/rknn/
COPY build/body.rknn build/front.onnx build/tail.onnx /opt/rknn/
COPY rk3588.mjs work-dist/

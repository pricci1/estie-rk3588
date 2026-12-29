ARG STORYTELLER_TAG=web-v3.0.0-beta
FROM python:3.12-slim-bookworm AS compiler
WORKDIR /build
RUN apt-get update && apt-get install -y --no-install-recommends gcc libc6-dev libgl1 libglib2.0-0
RUN pip install --no-cache-dir rknn-toolkit2==2.5.0
ARG SDK=https://raw.githubusercontent.com/airockchip/rknn-toolkit2/2c723177a94fac65cbc036d722907ddbc91980cf/rknpu2/runtime/Linux/librknn_api
ADD --checksum=sha256:2d4160cd868efd7b83a72587e411c16d6972da5876e067bd73665cea778ce666 ${SDK}/include/rknn_api.h rknn_api.h
ADD --checksum=sha256:4b6cc575bedf8952b13db4b1190fa3b3d2ac213f00be774ff6ccd19d651970c0 ${SDK}/aarch64/librknnrt.so librknnrt.so
COPY encoder.c .
RUN chmod 644 librknnrt.so && gcc -O2 -Wall encoder.c -L. -lrknnrt -Wl,-rpath,'$ORIGIN' -o encoder
COPY convert.py .
WORKDIR /output
CMD ["python", "/build/convert.py"]

FROM registry.gitlab.com/storyteller-platform/storyteller:${STORYTELLER_TAG}
RUN --mount=type=bind,source=patch.mjs,target=/tmp/patch.mjs node /tmp/patch.mjs
COPY --from=compiler /build/encoder /build/librknnrt.so /opt/rknn/
COPY build/body.rknn build/front.onnx build/tail.onnx /opt/rknn/
COPY rk3588.mjs work-dist/

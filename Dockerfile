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

FROM node:24-bookworm-slim
WORKDIR /app
# Links a pushed GHCR package to this repository.
LABEL org.opencontainers.image.source=https://github.com/pricci1/storyteller-rk3588
RUN apt-get update && apt-get install -y --no-install-recommends ffmpeg && rm -rf /var/lib/apt/lists/*
# Transformers 4.4 loads a second, incompatible native ONNX runtime on arm64.
RUN ONNXRUNTIME_NODE_INSTALL=skip npm install --no-audit --no-fund \
    estie@0.1.3 @storyteller/ghost-story@0.4.2 @huggingface/transformers@4.3.0 && npm cache clean --force
COPY rk3588.mjs node_modules/@storyteller/ghost-story/dist/emission/
RUN node --input-type=module <<'JS'
import { readFileSync, writeFileSync } from 'node:fs'
const file = 'node_modules/@storyteller/ghost-story/dist/emission/ConvCtcOnnx.js'
const source = readFileSync(file, 'utf8')
const hook = 'const session = await InferenceSession.create('
if (source.split(hook).length !== 2) throw Error('Ghost Story session hook changed')
writeFileSync(file, `import { createQuartzSession } from './rk3588.mjs'\n` +
  source.replace(hook, 'const session = await createQuartzSession('))
await import('@storyteller/ghost-story')
JS
COPY --from=encoder /build/encoder /build/librknnrt.so /opt/rknn/
COPY build/body.rknn build/front.onnx build/tail.onnx /opt/rknn/
USER node
CMD ["node", "node_modules/estie/dist/bin.js", "serve", "--host", "0.0.0.0", "--device", "cpu", "--batch-size", "1", "--model-dir", "/models"]

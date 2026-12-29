# Storyteller v3 on the RK3588 NPU

Unofficial NPU acceleration for English audiobook alignment. Run [stock Storyteller](https://gitlab.com/storyteller-platform/storyteller) with an [Estie](https://www.npmjs.com/package/estie) CTC sidecar. Estie runs most of QuartzNet on the NPU for full 38-second windows; the CPU handles the audio frontend, final layers, short windows, and fallback.

The Orange Pi 5 Plus prototype used Storyteller `v3.0.0-beta.72`, Estie `0.1.3`, Ghost Story `0.4.2`, and Transformers `4.3.0`. A new image still needs its own hardware check.

## Set up the sidecar

You need an existing Storyteller Compose installation on ARM64 Linux with a working RK3588 NPU driver.

1. Run a job with **local CTC** and **English QuartzNet** on stock Storyteller to download the original model. The default model directory is `data/ghost-story/models/quartznet15x5-en` next to `compose.yaml`. If you keep it elsewhere, set `QUARTZNET_MODEL_DIR` to its host path. The sidecar's non-root user must be able to read the files.
2. Back up Storyteller and wait for it to go idle. Merge [the Compose example](compose.example.yaml) into your existing `compose.yaml`. Keep your web volumes, ports, secrets and networks. If migrating from the old patched web image, restore the stock image and remove the NPU device mapping from `web`. Only `estie` needs the device.
3. In your Compose `.env`, set `ESTIE_API_KEY` to a private random value (generate one with `openssl rand -hex 32`). Set `RKNN_NPU_GID` to the output of `stat -Lc %g /dev/dri/by-path/platform-fdab0000.npu-card`. If your host path differs, use it in `stat` and set `RKNN_NPU_DEVICE` to match. Keep `/dev/dri/card1` inside the sidecar. Do not publish an Estie port or add Estie to a public network: the services use authenticated HTTP on the private Docker network.
4. Choose an Estie image from [Releases](https://github.com/pricci1/estie-rk3588/releases) and its matching stock Storyteller version, or [build locally](#build-locally) if no verified sidecar has been released. Set `ESTIE_IMAGE` to the versioned sidecar tag for reproducibility. For a published sidecar, deploy with:

   ```sh
   docker compose pull web estie
   docker compose up -d --wait web estie
   ```

5. In Storyteller's alignment settings, choose **CTC server**, set its URL to `http://estie:8765` and enter the same API key. Select **English QuartzNet** (`quartznet15x5`), **FP32**, and **batch size 1**. Estie uses `--device cpu` for the ONNX portions of inference.
6. Run a fresh English read-aloud job with at least 38 seconds of audio. Check `docker compose logs estie` for `[rk3588] QuartzNet: encoded 38 s on NPU`. Cached emissions do not rerun inference. To switch back, select **local CTC** before stopping Estie; the web image stays stock.

`estie-latest` tracks the newest verified sidecar in `ghcr.io/pricci1/estie-rk3588`. The old `latest` and `v3.0.0-beta.72-rk3588` tags remain patched web images in `ghcr.io/pricci1/storyteller-rk3588`; never use them on `estie`.

## Build locally

Install Docker with BuildKit, `flock`, Python 3, OpenSSL and FFmpeg with `flite` support. From the directory containing your Storyteller `compose.yaml`:

```sh
git clone https://github.com/pricci1/estie-rk3588 rknn
bash rknn/build.sh
```

The build script uses stock beta.72 for the check by default. Pass a `web-v3.0.0-beta.*` tag or an upstream ARM64 `sha256:…` digest to test a different stock image. Export `QUARTZNET_MODEL_DIR` or `RKNN_NPU_DEVICE` if overriding the default host paths; the script does not read Compose's `.env`.

The script checks the model hashes, converts the original ONNX model on the board, and runs a fresh stock Storyteller + Estie alignment on a disposable private network. It doesn't use your existing books, database, or API key. It retags `estie-rk3588:current` only after a successful check and saves the prior `current` as `estie-rk3588:previous`.

For a local image, set `ESTIE_IMAGE=estie-rk3588:current` and `ESTIE_PULL_POLICY=never` in `.env`, then run `docker compose up -d --wait web estie`. To upgrade the sidecar, pull the repo, rerun `bash rknn/build.sh`, and recreate `estie` after the check passes. You can choose `estie-rk3588:previous` to roll back the sidecar without changing Storyteller.

## Candidate images

The daily/on-demand [Candidate workflow](.github/workflows/candidate.yml) checks model file hashes, converts the model with the public x86_64 compiler path, and builds an ARM64 Estie image. The smoke test runs it alongside the exact stock Storyteller ARM64 digest under emulation, with no NPU. It checks web health, Estie authentication, CPU fallback after attempting RKNN, and that all 20 sentences in a fresh fixture align and receive timings through the CTC server.

A passing run publishes an `estie-candidate-<upstream-digest>-<commit>` tag and opens a **Verify Estie candidate** issue. Use **force** to rebuild for an upstream digest that already has an Estie issue. Set the `PUBLISH_CANDIDATES` repository variable to `false` to skip publication; the issue then gives local build instructions and cannot promote a release.

**Candidates are not hardware-verified.** On the RK3588, run the issue's `bash rknn/build.sh --check` command, which pins both the sidecar and stock Storyteller by digest. The check requires a successful 38-second NPU window and rejects RKNN failures that switch to CPU. Close the issue as completed only after `NPU check passed`. Do not attach the board as a runner to this public repository.

The [Promote workflow](.github/workflows/promote.yml) tags the exact verified sidecar as `<version>-estie-rk3588` and, if newest, `estie-latest`, then publishes a GitHub Release. It will not replace existing version tags with a different digest. If the close event was missed, run promotion manually with the issue number.

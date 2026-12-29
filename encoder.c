#include <signal.h>
#include <stdio.h>
#include <sys/prctl.h>
#include <unistd.h>
#include "rknn_api.h"

// One fixed-size QuartzNet window per request. Keep vendor logs off the pipe.
int main(void) {
    // Storyteller can terminate the spawning thread without running JS cleanup.
    if (prctl(PR_SET_PDEATHSIG, SIGKILL) || getppid() == 1) return 1;
    FILE *reply = fdopen(dup(STDOUT_FILENO), "wb");
    if (!reply || dup2(STDERR_FILENO, STDOUT_FILENO) < 0) return 1;
    static float features[64 * 3801];
    static float encoded[512 * 1901];
    rknn_context ctx;
    // Bound vendor calls even if cancellation raced startup before prctl.
    alarm(20);
    if (rknn_init(&ctx, "body.rknn", 0, 0, NULL) != 0) return 1;
    if (rknn_set_core_mask(ctx, RKNN_NPU_CORE_0_1_2) != 0) return 1;
    alarm(0);
    while (fread(features, sizeof(features), 1, stdin) == 1) {
        alarm(20);
        rknn_input input = {.buf = features, .size = sizeof(features),
                            .type = RKNN_TENSOR_FLOAT32, .fmt = RKNN_TENSOR_NCHW};
        rknn_output output = {.buf = encoded, .size = sizeof(encoded),
                              .want_float = 1, .is_prealloc = 1};
        if (rknn_inputs_set(ctx, 1, &input) || rknn_run(ctx, NULL) ||
            rknn_outputs_get(ctx, 1, &output, NULL) ||
            rknn_outputs_release(ctx, 1, &output)) return 1;
        if (fwrite(encoded, sizeof(encoded), 1, reply) != 1 || fflush(reply)) return 1;
        alarm(0);
    }
    alarm(20);
    return rknn_destroy(ctx);
}

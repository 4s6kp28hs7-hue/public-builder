// What LlamaEngine.look does in the app (LocalModels.swift), on a thread with the stack given: 512 KB is what a
// DispatchQueue gives. look <model> <mmproj> <rgb> <w> <h> <stack KB> <tokens>
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "llama.h"
#include "mtmd.h"
#include "mtmd-helper.h"
static char **A;
static void quiet(enum ggml_log_level l, const char *t, void *u) { (void)u; if (l >= GGML_LOG_LEVEL_WARN) fputs(t, stderr); }
// how much of the stack was used: it is painted first
static unsigned char *low; static size_t painted;
static void used(const char *s) {
    size_t i = 0; while (i < painted && low[i] == 0xA5) i++;
    printf("%s: %zu KB of stack used\n", s, (painted - i) / 1024); fflush(stdout);
}
static void *work(void *u) {
    (void)u;
    size_t kb = atoi(A[6]);
    char here; painted = kb * 1024 - 40 * 1024; low = (unsigned char *)&here - painted - 4096;
    for (size_t i = painted; i-- > 0;) ((volatile unsigned char *)low)[i] = 0xA5;
    llama_backend_init(); llama_log_set(quiet, 0); mtmd_helper_log_set(quiet, 0);
    struct llama_model_params mp = llama_model_default_params(); mp.n_gpu_layers = 99;
    struct llama_model *m = llama_model_load_from_file(A[1], mp);
    struct llama_context_params cp = llama_context_default_params(); cp.n_ctx = 4096; cp.n_batch = 512; cp.n_ubatch = 512;
    struct llama_context *c = llama_init_from_model(m, cp);
    used("model open");
    struct mtmd_context_params p = mtmd_context_params_default();
    p.use_gpu = true; p.print_timings = false; p.warmup = true; p.n_threads = 4; p.image_max_tokens = atoi(A[7]);
    mtmd_context *see = mtmd_init_from_file(A[2], m, p);
    if (!see) { puts("no eyes"); return 0; }
    used("eyes open");
    int w = atoi(A[4]), h = atoi(A[5]); unsigned char *rgb = malloc(w * h * 3); FILE *f = fopen(A[3], "rb"); if (fread(rgb, 1, w * h * 3, f) == 0) return 0; fclose(f);
    mtmd_bitmap *b = mtmd_bitmap_init(w, h, rgb);
    const char *q = "<|im_start|>user\n<__media__>\nChe errore c'\u00e8 in questo codice e come lo correggo?<|im_end|>\n<|im_start|>assistant\n<think>\n\n</think>\n\n";
    mtmd_input_chunks *k = mtmd_input_chunks_init();
    mtmd_input_text t = { q, strlen(q), true, true };
    const mtmd_bitmap *bs[1] = { b };
    printf("tokenize %d\n", mtmd_tokenize(see, k, &t, bs, 1));
    llama_pos at = 0; size_t n = mtmd_input_chunks_size(k);
    for (size_t i = 0; i < n; i++) {
        llama_pos next = at;
        int e = mtmd_helper_eval_chunk_single(see, c, mtmd_input_chunks_get(k, i), at, 0, 512, i == n - 1, &next);
        printf("chunk %zu: %d, position %d to %d\n", i, e, at, next); at = next;
    }
    used("picture read");
    mtmd_bitmap_free(b); mtmd_input_chunks_free(k); mtmd_free(see);
    struct llama_sampler *s = llama_sampler_chain_init(llama_sampler_chain_default_params()); llama_sampler_chain_add(s, llama_sampler_init_greedy());
    const struct llama_vocab *v = llama_model_get_vocab(m); struct llama_batch_ext *x = llama_batch_ext_init(c);
    for (int i = 0; i < 160; i++) {
        llama_token id = llama_sampler_sample(s, c, -1); if (llama_vocab_is_eog(v, id)) break;
        char z[256]; int l = llama_token_to_piece(v, id, z, 256, 0, false); fwrite(z, 1, l > 0 ? l : 0, stdout);
        llama_batch_ext_clear(x); int j = llama_batch_ext_add_token(x, 0, id); llama_pos o = at + i;
        llama_batch_ext_set_pos(x, j, &o); llama_batch_ext_set_output_logits(x, j, true);
        if (llama_process(c, LLAMA_PROCESS_TYPE_DECODE, x)) break;
    }
    puts("\ndone"); fflush(stdout);
    return 0;
}
int main(int n, char **a) {
    if (n < 8) return 2;
    A = a; pthread_attr_t t; pthread_attr_init(&t); pthread_attr_setstacksize(&t, atoi(a[6]) * 1024);
    pthread_t p; if (pthread_create(&p, &t, work, 0)) return 3; pthread_join(p, 0); return 0;
}

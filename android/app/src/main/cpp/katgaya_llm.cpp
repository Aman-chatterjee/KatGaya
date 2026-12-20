// Small JNI bridge to llama.cpp: load a GGUF model, keep a fixed prompt
// prefix (the system prompt) evaluated once, then complete many short
// prompts after it with greedy decoding. All calls come from one
// background thread in LocalModel.kt; a mutex guards against misuse.

#include <android/log.h>
#include <jni.h>

#include <algorithm>
#include <cstdint>
#include <mutex>
#include <string>
#include <vector>

#include "llama.h"

#define TAG "KatGayaModel"
#define LOGI(...) __android_log_print(ANDROID_LOG_INFO, TAG, __VA_ARGS__)
#define LOGE(...) __android_log_print(ANDROID_LOG_ERROR, TAG, __VA_ARGS__)

namespace {

constexpr int kCtx = 2048;
constexpr int kBatch = 256;

std::mutex g_mu;
llama_model *g_model = nullptr;
llama_context *g_ctx = nullptr;
llama_sampler *g_smpl = nullptr;
llama_batch_ext *g_batch = nullptr;
std::vector<uint8_t> g_prefix_state;  // sequence 0 after the prefix
int g_prefix_len = 0;

void log_cb(ggml_log_level level, const char *text, void *) {
    if (level >= GGML_LOG_LEVEL_WARN) __android_log_print(ANDROID_LOG_WARN, TAG, "%s", text);
}

std::string jstr(JNIEnv *env, jstring s) {
    const char *c = env->GetStringUTFChars(s, nullptr);
    std::string out(c);
    env->ReleaseStringUTFChars(s, c);
    return out;
}

std::vector<llama_token> tokenize(const std::string &s) {
    const llama_vocab *vocab = llama_model_get_vocab(g_model);
    const int n = -llama_tokenize(vocab, s.c_str(), (int32_t) s.size(), nullptr, 0, false, true);
    std::vector<llama_token> t(std::max(n, 0));
    if (n <= 0 || llama_tokenize(vocab, s.c_str(), (int32_t) s.size(), t.data(), n, false, true) < 0) {
        t.clear();
    }
    return t;
}

// Evaluates tokens from position pos0 in batches; logits for the last one.
bool feed(const std::vector<llama_token> &toks, int pos0) {
    for (size_t i = 0; i < toks.size(); i += kBatch) {
        const int n = (int) std::min<size_t>(kBatch, toks.size() - i);
        llama_batch_ext_clear(g_batch);
        for (int j = 0; j < n; j++) {
            const int32_t idx = llama_batch_ext_add_token(g_batch, 0, toks[i + j]);
            const llama_pos p = pos0 + (int) i + j;
            llama_batch_ext_set_pos(g_batch, idx, &p);
        }
        if (i + n == toks.size()) llama_batch_ext_set_output_logits(g_batch, n - 1, true);
        const int rc = llama_process(g_ctx, LLAMA_PROCESS_TYPE_DECODE, g_batch);
        if (rc != 0) {
            LOGE("decode failed: %d", rc);
            return false;
        }
    }
    return true;
}

void free_all() {
    if (g_batch) llama_batch_ext_free(g_batch);
    if (g_smpl) llama_sampler_free(g_smpl);
    if (g_ctx) llama_free(g_ctx);
    if (g_model) llama_model_free(g_model);
    g_batch = nullptr;
    g_smpl = nullptr;
    g_ctx = nullptr;
    g_model = nullptr;
    g_prefix_state.clear();
    g_prefix_len = 0;
}

}  // namespace

extern "C" JNIEXPORT jboolean JNICALL
Java_com_example_expense_1tracker_LocalModel_nativeLoad(JNIEnv *env, jobject, jstring jpath, jint threads) {
    std::lock_guard<std::mutex> lock(g_mu);
    free_all();
    llama_log_set(log_cb, nullptr);
    llama_backend_init();

    const std::string path = jstr(env, jpath);
    llama_model_params mp = llama_model_default_params();
    mp.n_gpu_layers = 0;
    g_model = llama_model_load_from_file(path.c_str(), mp);
    if (!g_model) {
        LOGE("could not load model");
        return JNI_FALSE;
    }
    llama_context_params cp = llama_context_default_params();
    cp.n_ctx = kCtx;
    cp.n_batch = kBatch;
    cp.n_ubatch = kBatch;
    cp.n_threads = threads;
    cp.n_threads_batch = threads;
    g_ctx = llama_init_from_model(g_model, cp);
    if (!g_ctx) {
        LOGE("could not create context");
        free_all();
        return JNI_FALSE;
    }
    g_batch = llama_batch_ext_init(g_ctx);
    g_smpl = llama_sampler_chain_init(llama_sampler_chain_default_params());
    llama_sampler_chain_add(g_smpl, llama_sampler_init_greedy());
    LOGI("model loaded, %d threads", threads);
    return JNI_TRUE;
}

// Evaluates the fixed start of every prompt once and remembers the result.
extern "C" JNIEXPORT jboolean JNICALL
Java_com_example_expense_1tracker_LocalModel_nativeSetPrefix(JNIEnv *env, jobject, jstring jprefix) {
    std::lock_guard<std::mutex> lock(g_mu);
    if (!g_ctx) return JNI_FALSE;
    const auto toks = tokenize(jstr(env, jprefix));
    llama_memory_clear(llama_get_memory(g_ctx), true);
    if (toks.empty() || !feed(toks, 0)) return JNI_FALSE;
    const size_t size = llama_state_seq_get_size(g_ctx, 0);
    g_prefix_state.resize(size);
    llama_state_seq_get_data(g_ctx, g_prefix_state.data(), size, 0);
    g_prefix_len = (int) toks.size();
    LOGI("prefix ready: %d tokens, %zu bytes of state", g_prefix_len, size);
    return JNI_TRUE;
}

// Prefix + suffix, then greedy generation. Stops at end of turn, at
// maxTokens, or when a top-level JSON object closes (if stopAtJson).
extern "C" JNIEXPORT jbyteArray JNICALL
Java_com_example_expense_1tracker_LocalModel_nativeComplete(JNIEnv *env, jobject, jstring jsuffix,
                                                           jint maxTokens, jboolean stopAtJson) {
    std::lock_guard<std::mutex> lock(g_mu);
    if (!g_ctx) return nullptr;

    llama_memory_clear(llama_get_memory(g_ctx), true);
    int pos = 0;
    if (!g_prefix_state.empty()) {
        if (llama_state_seq_set_data(g_ctx, g_prefix_state.data(), g_prefix_state.size(), 0) == 0) {
            LOGE("could not restore prefix");
            return nullptr;
        }
        pos = g_prefix_len;
    }
    const auto toks = tokenize(jstr(env, jsuffix));
    if (toks.empty() || pos + (int) toks.size() + maxTokens >= kCtx) return nullptr;
    if (!feed(toks, pos)) return nullptr;
    pos += (int) toks.size();

    const llama_vocab *vocab = llama_model_get_vocab(g_model);
    llama_sampler_reset(g_smpl);
    std::string out;
    int depth = 0;
    bool started = false;
    for (int i = 0; i < maxTokens; i++) {
        const llama_token t = llama_sampler_sample(g_smpl, g_ctx, -1);
        if (llama_vocab_is_eog(vocab, t)) break;
        char buf[256];
        const int n = llama_token_to_piece(vocab, t, buf, sizeof(buf), 0, false);
        if (n > 0) {
            const std::string piece(buf, n);
            out += piece;
            if (stopAtJson) {
                for (char c : piece) {
                    if (c == '{') { depth++; started = true; }
                    else if (c == '}') depth--;
                }
                if (started && depth <= 0) break;
            }
        }
        if (!feed({t}, pos++)) break;
    }
    // Raw UTF-8 bytes (NewStringUTF can't take every character).
    jbyteArray arr = env->NewByteArray((jsize) out.size());
    env->SetByteArrayRegion(arr, 0, (jsize) out.size(), reinterpret_cast<const jbyte *>(out.data()));
    return arr;
}

extern "C" JNIEXPORT void JNICALL
Java_com_example_expense_1tracker_LocalModel_nativeFree(JNIEnv *, jobject) {
    std::lock_guard<std::mutex> lock(g_mu);
    free_all();
}

extern "C" JNIEXPORT jstring JNICALL
Java_com_example_expense_1tracker_LocalModel_nativeInfo(JNIEnv *env, jobject) {
    return env->NewStringUTF(llama_print_system_info());
}

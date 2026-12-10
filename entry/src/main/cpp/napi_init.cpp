#include "embedding_napi.h"
#include "reranker_runner.h"
// Derived from Turbo1123/turbo-ai-chat-harmonyos and subsequently modified.
// See README.md and Git history for provenance and change details.

#include "mnn_llm_runner.h"
#include "laya_decision.h"
#include "h2o_napi.h"
#include "mnn_cpu_capacity.h"

#include <algorithm>
#include <cstdint>
#include <cmath>
#include <chrono>
#include <exception>
#include <unistd.h>
#include <string>
#include <vector>
#include <memory>

#include "napi/native_api.h"

namespace {

MnnLlmRunner g_runner;
std::mutex g_titleMutex;
std::shared_ptr<std::atomic_bool> g_titleCancellation;

using StreamClock = std::chrono::steady_clock;

struct StreamChunk {
    std::string value;
    StreamClock::time_point enqueuedAt;
};

struct StreamWork {
    napi_env env = nullptr;
    napi_async_work work = nullptr;
    napi_deferred deferred = nullptr;
    napi_threadsafe_function callback = nullptr;
    std::string prompt;
    std::string endWith;
    std::vector<MnnLlmRunner::ChatTurn> chatMessages;
    bool useChatMessages = false;
    bool useImage = false;
    std::vector<MnnLlmRunner::ImageData> images;
    MnnLlmRunner::SamplingConfig sampling;
    MnnLlmRunner::GenerationResult output;
    std::shared_ptr<std::atomic_bool> titleCancellation;
    std::string error;
};

struct AsyncGenerateWork {
    napi_env env = nullptr;
    napi_async_work work = nullptr;
    napi_deferred deferred = nullptr;
    std::string prompt;
    MnnLlmRunner::SamplingConfig sampling;
    std::string output;
    std::string error;
};

struct PrepareChatWork {
    napi_async_work work = nullptr;
    napi_deferred deferred = nullptr;
    std::vector<MnnLlmRunner::ChatTurn> messages;
    int thinkingMode = -1;
    std::vector<MnnLlmRunner::ImageData> images;
    MnnLlmRunner::PreparedChatInput output;
    std::string error;
};

struct AsyncLoadWork {
    napi_env env = nullptr;
    napi_async_work work = nullptr;
    napi_deferred deferred = nullptr;
    std::string configPath;
    int32_t threadNum = 4;
    MnnLlmRunner::SamplingConfig sampling;
    std::string error;
};

struct LayaDecisionWork {
    napi_async_work work = nullptr;
    napi_deferred deferred = nullptr;
    std::string modelPath;
    std::string tokenizerPath;
    int threads = 4;
    std::string state;
    std::string type;
    std::string instruction;
    std::vector<std::string> options;
    std::string output;
    std::string error;
};

struct LayaReleaseWork {
    napi_async_work work = nullptr;
    napi_deferred deferred = nullptr;
};

std::string ReadString(napi_env env, napi_value value) {
    size_t length = 0;
    napi_get_value_string_utf8(env, value, nullptr, 0, &length);
    std::vector<char> buffer(length + 1);
    napi_get_value_string_utf8(env, value, buffer.data(), buffer.size(), &length);
    return std::string(buffer.data(), length);
}

int32_t ReadOptionalInt(napi_env env, napi_value* args, size_t argc, size_t index, int32_t fallback) {
    if (index >= argc || args[index] == nullptr) {
        return fallback;
    }

    napi_valuetype type = napi_undefined;
    napi_typeof(env, args[index], &type);
    if (type != napi_number) {
        return fallback;
    }

    int32_t value = fallback;
    napi_get_value_int32(env, args[index], &value);
    return value;
}

napi_value MakeString(napi_env env, const std::string& value) {
    napi_value result = nullptr;
    napi_create_string_utf8(env, value.c_str(), value.size(), &result);
    return result;
}

napi_value MnnRuntimeVersion(napi_env env, napi_callback_info) {
    return MakeString(env, MNN_RUNTIME_VERSION);
}

double ReadNamedDouble(napi_env env, napi_value object, const char* name, double fallback) {
    bool hasProperty = false;
    napi_has_named_property(env, object, name, &hasProperty);
    if (!hasProperty) {
        return fallback;
    }

    napi_value value = nullptr;
    napi_get_named_property(env, object, name, &value);
    if (value == nullptr) {
        return fallback;
    }

    napi_valuetype type = napi_undefined;
    napi_typeof(env, value, &type);
    if (type != napi_number) {
        return fallback;
    }

    double result = fallback;
    napi_get_value_double(env, value, &result);
    return result;
}

int32_t ReadNamedInt(napi_env env, napi_value object, const char* name, int32_t fallback) {
    bool hasProperty = false;
    napi_has_named_property(env, object, name, &hasProperty);
    if (!hasProperty) {
        return fallback;
    }

    napi_value value = nullptr;
    napi_get_named_property(env, object, name, &value);
    if (value == nullptr) {
        return fallback;
    }

    napi_valuetype type = napi_undefined;
    napi_typeof(env, value, &type);
    if (type != napi_number) {
        return fallback;
    }

    int32_t result = fallback;
    napi_get_value_int32(env, value, &result);
    return result;
}

MnnLlmRunner::SamplingConfig ReadSamplingConfig(
    napi_env env,
    napi_value* args,
    size_t argc,
    size_t maxTokensIndex,
    int32_t fallbackMaxTokens,
    size_t settingsIndex) {
    MnnLlmRunner::SamplingConfig sampling;
    sampling.maxNewTokens = std::clamp(
        ReadOptionalInt(env, args, argc, maxTokensIndex, fallbackMaxTokens),
        1,
        4096);

    if (settingsIndex >= argc || args[settingsIndex] == nullptr) {
        return sampling;
    }

    napi_valuetype type = napi_undefined;
    napi_typeof(env, args[settingsIndex], &type);
    if (type != napi_object) {
        return sampling;
    }

    sampling.temperature = std::clamp(ReadNamedDouble(env, args[settingsIndex], "temperature", sampling.temperature), 0.0, 2.0);
    sampling.topP = std::clamp(ReadNamedDouble(env, args[settingsIndex], "topP", sampling.topP), 0.05, 1.0);
    sampling.topP = std::clamp(ReadNamedDouble(env, args[settingsIndex], "top_p", sampling.topP), 0.05, 1.0);
    sampling.topK = std::clamp(ReadNamedInt(env, args[settingsIndex], "topK", sampling.topK), 1, 256);
    sampling.topK = std::clamp(ReadNamedInt(env, args[settingsIndex], "top_k", sampling.topK), 1, 256);
    sampling.repetitionPenalty = std::clamp(
        ReadNamedDouble(env, args[settingsIndex], "repetitionPenalty", sampling.repetitionPenalty),
        1.0,
        2.0);
    sampling.repetitionPenalty = std::clamp(
        ReadNamedDouble(env, args[settingsIndex], "repetition_penalty", sampling.repetitionPenalty),
        1.0,
        2.0);
    sampling.frequencyPenalty = std::clamp(
        ReadNamedDouble(env, args[settingsIndex], "frequencyPenalty", sampling.frequencyPenalty),
        0.0,
        2.0);
    sampling.presencePenalty = std::clamp(
        ReadNamedDouble(env, args[settingsIndex], "presencePenalty", sampling.presencePenalty),
        0.0,
        2.0);
    sampling.penaltyWindow = std::clamp(
        ReadNamedInt(env, args[settingsIndex], "penaltyWindow", sampling.penaltyWindow),
        0,
        2048);
    napi_value thinking = nullptr;
    napi_valuetype thinkingType = napi_undefined;
    if (napi_get_named_property(env, args[settingsIndex], "thinkingEnabled", &thinking) == napi_ok &&
        napi_typeof(env, thinking, &thinkingType) == napi_ok && thinkingType == napi_boolean) {
        bool enabled = false;
        napi_get_value_bool(env, thinking, &enabled);
        sampling.thinkingMode = enabled ? 1 : 0;
    }
    napi_value cacheScope = nullptr;
    napi_valuetype cacheScopeType = napi_undefined;
    if (napi_get_named_property(env, args[settingsIndex], "kvCacheScope", &cacheScope) == napi_ok &&
        napi_typeof(env, cacheScope, &cacheScopeType) == napi_ok && cacheScopeType == napi_string) {
        sampling.kvCacheScope = ReadString(env, cacheScope);
    }
    napi_value trace = nullptr;
    if (napi_get_named_property(env, args[settingsIndex], "performanceTrace", &trace) == napi_ok) {
        napi_get_value_bool(env, trace, &sampling.performanceTrace);
    }
    return sampling;
}

napi_value MakeGenerationResult(napi_env env, const MnnLlmRunner::GenerationResult& value) {
    napi_value result = nullptr;
    napi_create_object(env, &result);

    napi_value text = MakeString(env, value.text);
    napi_set_named_property(env, result, "text", text);

    napi_value generatedTokens = nullptr;
    napi_create_int32(env, value.generatedTokens, &generatedTokens);
    napi_set_named_property(env, result, "generatedTokens", generatedTokens);

    napi_value reusedInputTokens = nullptr;
    napi_create_int32(env, value.reusedInputTokens, &reusedInputTokens);
    napi_set_named_property(env, result, "reusedInputTokens", reusedInputTokens);

    if (value.generatedTokensEstimated) {
        napi_value estimated = nullptr;
        napi_get_boolean(env, true, &estimated);
        napi_set_named_property(env, result, "generatedTokensEstimated", estimated);
    }

    if (value.inputTokens >= 0) {
        napi_value inputTokens = nullptr;
        napi_create_int32(env, value.inputTokens, &inputTokens);
        napi_set_named_property(env, result, "inputTokens", inputTokens);
    }

    if (value.prefillMs >= 0 && value.decodeMs >= 0 && value.visionMs >= 0) {
        napi_value timing = nullptr;
        napi_create_object(env, &timing);
        napi_value prefill = nullptr;
        napi_create_double(env, value.prefillMs, &prefill);
        napi_set_named_property(env, timing, "prefillMs", prefill);
        napi_value decode = nullptr;
        napi_create_double(env, value.decodeMs, &decode);
        napi_set_named_property(env, timing, "decodeMs", decode);
        napi_value vision = nullptr;
        napi_create_double(env, value.visionMs, &vision);
        napi_set_named_property(env, timing, "visionMs", vision);
        napi_set_named_property(env, result, "nativeTiming", timing);
    }

    if (value.timing.elapsedMs >= 0) {
        napi_value timing = nullptr;
        napi_create_object(env, &timing);
        const auto number = [&](const char* name, double value) {
            if (value < 0) return;
            napi_value field = nullptr;
            napi_create_double(env, value, &field);
            napi_set_named_property(env, timing, name, field);
        };
        const auto flag = [&](const char* name, bool value) {
            napi_value field = nullptr;
            napi_get_boolean(env, value, &field);
            napi_set_named_property(env, timing, name, field);
        };
        const auto array = [&](const char* name, const auto& values) {
            if (values.empty()) return;
            napi_value list = nullptr;
            napi_create_array_with_length(env, values.size(), &list);
            for (uint32_t i = 0; i < values.size(); ++i) {
                napi_value field = nullptr;
                napi_create_double(env, values[i], &field);
                napi_set_element(env, list, i, field);
            }
            napi_set_named_property(env, timing, name, list);
        };
        number("elapsedMs", value.timing.elapsedMs);
        number("firstTokenMs", value.timing.firstTokenMs);
        number("lastTokenMs", value.timing.lastTokenMs);
        number("samplingMs", value.timing.samplingMs);
        number("observedTokens", value.timing.observedTokens);
        number("terminalTokens", value.timing.terminalTokens);
        flag("tokenTimingComplete", value.timing.tokenTimingComplete);
        flag("traceTruncated", value.timing.traceTruncated);
        array("tokenTimesMs", value.timing.tokenTimesMs);
        array("chunkTimesMs", value.timing.chunkTimesMs);
        array("chunkTokenCounts", value.timing.chunkTokenCounts);
        napi_set_named_property(env, result, "engineTiming", timing);
    }

    napi_value stopReason = MakeString(env, value.stopReason);
    napi_set_named_property(env, result, "stopReason", stopReason);

    return result;
}

bool ReadChatMessages(napi_env env, napi_value value, std::vector<MnnLlmRunner::ChatTurn>& messages, std::string& error) {
    bool isArray = false;
    napi_is_array(env, value, &isArray);
    if (!isArray) {
        error = "chat messages must be an array";
        return false;
    }

    uint32_t length = 0;
    napi_get_array_length(env, value, &length);
    messages.clear();
    messages.reserve(length);

    for (uint32_t i = 0; i < length; ++i) {
        napi_value item = nullptr;
        napi_get_element(env, value, i, &item);
        if (item == nullptr) {
            continue;
        }

        bool hasRole = false;
        bool hasContent = false;
        napi_has_named_property(env, item, "role", &hasRole);
        napi_has_named_property(env, item, "content", &hasContent);
        if (!hasRole || !hasContent) {
            error = "each chat message must have role and content";
            return false;
        }

        napi_value roleValue = nullptr;
        napi_value contentValue = nullptr;
        napi_get_named_property(env, item, "role", &roleValue);
        napi_get_named_property(env, item, "content", &contentValue);

        napi_valuetype roleType = napi_undefined;
        napi_valuetype contentType = napi_undefined;
        napi_typeof(env, roleValue, &roleType);
        napi_typeof(env, contentValue, &contentType);
        if (roleType != napi_string || contentType != napi_string) {
            error = "each chat message must have string role and content";
            return false;
        }

        std::string role = ReadString(env, roleValue);
        std::string content = ReadString(env, contentValue);
        if (!role.empty() && !content.empty()) {
            napi_value uris = nullptr;
            bool hasUris = false;
            uint32_t imageCount = 0;
            napi_get_named_property(env, item, "imageUris", &uris);
            if (uris != nullptr) napi_is_array(env, uris, &hasUris);
            if (hasUris) {
                napi_get_array_length(env, uris, &imageCount);
            } else {
                napi_value uri = nullptr;
                napi_get_named_property(env, item, "imageUri", &uri);
                if (uri != nullptr && !ReadString(env, uri).empty()) imageCount = 1;
            }
            messages.push_back({role, content, imageCount});
        }
    }

    if (messages.empty()) {
        error = "chat messages are empty";
        return false;
    }
    return true;
}

bool ReadRgbaImage(napi_env env, napi_value bufferValue, int32_t width, int32_t height,
    MnnLlmRunner::ImageData& image, std::string& error);

bool ReadImageList(napi_env env, napi_value value, std::vector<MnnLlmRunner::ImageData>& images, std::string& error) {
    bool isArray = false;
    uint32_t count = 0;
    if (value != nullptr) napi_is_array(env, value, &isArray);
    if (!isArray || napi_get_array_length(env, value, &count) != napi_ok) {
        error = "expected an array of image payloads";
        return false;
    }
    size_t totalPixels = 0;
    for (uint32_t index = 0; index < count; ++index) {
        napi_value item = nullptr, pixels = nullptr, w = nullptr, h = nullptr;
        int32_t width = 0, height = 0;
        if (napi_get_element(env, value, index, &item) != napi_ok ||
            napi_get_named_property(env, item, "pixels", &pixels) != napi_ok ||
            napi_get_named_property(env, item, "width", &w) != napi_ok ||
            napi_get_named_property(env, item, "height", &h) != napi_ok ||
            napi_get_value_int32(env, w, &width) != napi_ok ||
            napi_get_value_int32(env, h, &height) != napi_ok || width <= 0 || height <= 0) {
            error = "invalid image payload";
            return false;
        }
        totalPixels += static_cast<size_t>(width) * static_cast<size_t>(height);
        if (totalPixels > 8 * 640000) {
            error = "total image pixels exceed the request budget";
            return false;
        }
        MnnLlmRunner::ImageData image;
        if (!ReadRgbaImage(env, pixels, width, height, image, error)) return false;
        images.push_back(std::move(image));
    }
    return true;
}

napi_value PrepareChatInput(napi_env env, napi_callback_info info) {
    size_t argc = 3;
    napi_value args[3] = {nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    auto work = std::make_unique<PrepareChatWork>();
    if (argc == 0 || !ReadChatMessages(env, args[0], work->messages, work->error)) {
        napi_throw_error(env, nullptr, "prepareChatInput requires chat messages");
        return nullptr;
    }
    work->thinkingMode = ReadSamplingConfig(env, args, argc, argc, 0, 1).thinkingMode;
    if (argc >= 3 && !ReadImageList(env, args[2], work->images, work->error)) {
        napi_throw_error(env, nullptr, work->error.c_str());
        return nullptr;
    }
    napi_value promise = nullptr;
    napi_create_promise(env, &work->deferred, &promise);
    napi_value name = MakeString(env, "mnnPrepareChatInput");
    napi_create_async_work(env, nullptr, name,
        [](napi_env, void* data) {
            auto* work = static_cast<PrepareChatWork*>(data);
            try {
                work->output = g_runner.prepareChatInput(work->messages, work->thinkingMode,
                    work->images, work->error);
            } catch (const std::exception& error) {
                work->error = error.what();
            }
        },
        [](napi_env env, napi_status, void* data) {
            auto* work = static_cast<PrepareChatWork*>(data);
            if (!work->error.empty()) {
                napi_reject_deferred(env, work->deferred, MakeString(env, work->error));
            } else {
                napi_value result = nullptr;
                napi_create_object(env, &result);
                napi_set_named_property(env, result, "prompt", MakeString(env, work->output.prompt));
                napi_set_named_property(env, result, "modelConfig", MakeString(env, work->output.modelConfig));
                napi_value tokens = nullptr;
                napi_create_int32(env, work->output.inputTokens, &tokens);
                napi_set_named_property(env, result, "inputTokens", tokens);
                napi_resolve_deferred(env, work->deferred, result);
            }
            napi_delete_async_work(env, work->work);
            delete work;
        }, work.get(), &work->work);
    napi_queue_async_work(env, work->work);
    work.release();
    return promise;
}

bool ReadRgbaImage(
    napi_env env,
    napi_value bufferValue,
    int32_t width,
    int32_t height,
    MnnLlmRunner::ImageData& image,
    std::string& error) {
    if (width <= 0 || height <= 0) {
        error = "image width and height must be positive";
        return false;
    }

    bool isArrayBuffer = false;
    napi_is_arraybuffer(env, bufferValue, &isArrayBuffer);
    if (!isArrayBuffer) {
        error = "image payload must be an ArrayBuffer";
        return false;
    }

    void* data = nullptr;
    size_t byteLength = 0;
    napi_get_arraybuffer_info(env, bufferValue, &data, &byteLength);
    const size_t pixelCount = static_cast<size_t>(width) * static_cast<size_t>(height);
    const size_t expectedRgbaBytes = pixelCount * 4;
    if (data == nullptr || byteLength < expectedRgbaBytes) {
        error = "image ArrayBuffer is smaller than width * height * 4";
        return false;
    }

    const auto* rgba = static_cast<const uint8_t*>(data);
    image.width = width;
    image.height = height;
    image.rgb.resize(pixelCount * 3);
    for (size_t i = 0; i < pixelCount; ++i) {
        image.rgb[i * 3] = rgba[i * 4 + 2];
        image.rgb[i * 3 + 1] = rgba[i * 4 + 1];
        image.rgb[i * 3 + 2] = rgba[i * 4];
    }
    return true;
}

bool ReadThreadCount(napi_env env, napi_value* args, size_t argc, size_t index, int32_t& threads) {
    threads = std::min(4, MnnCpuThreadLimit());
    if (index >= argc) return true;
    napi_valuetype type;
    if (napi_typeof(env, args[index], &type) == napi_ok && type == napi_undefined) return true;
    double value = 0;
    if (napi_get_value_double(env, args[index], &value) != napi_ok || !std::isfinite(value) ||
        value < 1 || value > MnnCpuThreadLimit() || std::floor(value) != value) {
        napi_throw_range_error(env, nullptr, "Inference thread count is outside the device limit");
        return false;
    }
    threads = static_cast<int32_t>(value);
    return true;
}

napi_value LoadModel(napi_env env, napi_callback_info info) {
    size_t argc = 4;
    napi_value args[4] = {nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);

    if (argc < 1 || args[0] == nullptr) {
        napi_throw_error(env, nullptr, "loadModel requires a config.json path");
        return nullptr;
    }

    std::string configPath = ReadString(env, args[0]);
    int32_t threadNum = 4;
    if (!ReadThreadCount(env, args, argc, 1, threadNum)) return nullptr;
    MnnLlmRunner::SamplingConfig sampling = ReadSamplingConfig(env, args, argc, 2, 128, 3);

    std::string error;
    if (!g_runner.load(configPath, threadNum, sampling, error)) {
        napi_throw_error(env, nullptr, error.c_str());
        return nullptr;
    }

    return MakeString(env, "loaded: " + configPath);
}

napi_value LoadModelAsync(napi_env env, napi_callback_info info) {
    size_t argc = 4;
    napi_value args[4] = {nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);

    if (argc < 1 || args[0] == nullptr) {
        napi_throw_error(env, nullptr, "loadModelAsync requires a config.json path");
        return nullptr;
    }

    int32_t threads = 4;
    if (!ReadThreadCount(env, args, argc, 1, threads)) return nullptr;
    auto* work = new AsyncLoadWork();
    work->env = env;
    work->configPath = ReadString(env, args[0]);
    work->threadNum = threads;
    work->sampling = ReadSamplingConfig(env, args, argc, 2, 128, 3);

    napi_value promise = nullptr;
    napi_create_promise(env, &work->deferred, &promise);

    napi_value resourceName = nullptr;
    napi_create_string_utf8(env, "mnnLoadModelAsync", NAPI_AUTO_LENGTH, &resourceName);
    napi_create_async_work(
        env,
        nullptr,
        resourceName,
        [](napi_env, void* data) {
            auto* work = static_cast<AsyncLoadWork*>(data);
            if (!g_runner.load(work->configPath, work->threadNum, work->sampling, work->error)) {
                return;
            }
        },
        [](napi_env env, napi_status, void* data) {
            auto* work = static_cast<AsyncLoadWork*>(data);
            if (!work->error.empty()) {
                napi_value err = MakeString(env, work->error);
                napi_reject_deferred(env, work->deferred, err);
            } else {
                napi_value result = MakeString(env, "loaded: " + work->configPath);
                napi_resolve_deferred(env, work->deferred, result);
            }
            napi_delete_async_work(env, work->work);
            delete work;
        },
        work,
        &work->work);

    napi_queue_async_work(env, work->work);
    return promise;
}

napi_value Generate(napi_env env, napi_callback_info info) {
    size_t argc = 3;
    napi_value args[3] = {nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);

    if (argc < 1 || args[0] == nullptr) {
        napi_throw_error(env, nullptr, "generate requires a prompt");
        return nullptr;
    }

    std::string prompt = ReadString(env, args[0]);
    MnnLlmRunner::SamplingConfig sampling = ReadSamplingConfig(env, args, argc, 1, 128, 2);

    std::string error;
    std::string output = g_runner.generate(prompt, sampling, error);
    if (!error.empty()) {
        napi_throw_error(env, nullptr, error.c_str());
        return nullptr;
    }

    return MakeString(env, output);
}

napi_value GenerateAsync(napi_env env, napi_callback_info info) {
    size_t argc = 3;
    napi_value args[3] = {nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);

    if (argc < 1 || args[0] == nullptr) {
        napi_throw_error(env, nullptr, "generateAsync requires a prompt");
        return nullptr;
    }

    auto* work = new AsyncGenerateWork();
    work->env = env;
    work->prompt = ReadString(env, args[0]);
    work->sampling = ReadSamplingConfig(env, args, argc, 1, 64, 2);

    napi_value promise = nullptr;
    napi_create_promise(env, &work->deferred, &promise);

    napi_value resourceName = nullptr;
    napi_create_string_utf8(env, "mnnGenerateAsync", NAPI_AUTO_LENGTH, &resourceName);
    napi_create_async_work(
        env,
        nullptr,
        resourceName,
        [](napi_env, void* data) {
            auto* work = static_cast<AsyncGenerateWork*>(data);
            work->output = g_runner.generate(work->prompt, work->sampling, work->error);
        },
        [](napi_env env, napi_status, void* data) {
            auto* work = static_cast<AsyncGenerateWork*>(data);
            if (!work->error.empty()) {
                napi_value err = MakeString(env, work->error);
                napi_reject_deferred(env, work->deferred, err);
            } else {
                napi_value result = MakeString(env, work->output);
                napi_resolve_deferred(env, work->deferred, result);
            }
            napi_delete_async_work(env, work->work);
            delete work;
        },
        work,
        &work->work);

    napi_queue_async_work(env, work->work);
    return promise;
}

void CallStreamChunk(napi_env env, napi_value jsCallback, void*, void* data) {
    std::unique_ptr<StreamChunk> chunk(static_cast<StreamChunk*>(data));
    if (env == nullptr || jsCallback == nullptr || chunk == nullptr) {
        return;
    }

    napi_value global = nullptr;
    napi_get_global(env, &global);

    napi_value argv[2] = {nullptr};
    napi_create_string_utf8(env, chunk->value.c_str(), chunk->value.size(), &argv[0]);

    size_t argc = 1;
    if (chunk->enqueuedAt != StreamClock::time_point{}) {
        const double delay = std::chrono::duration<double, std::milli>(StreamClock::now() - chunk->enqueuedAt).count();
        napi_create_double(env, delay, &argv[1]);
        argc = 2;
    }
    napi_value result = nullptr;
    napi_call_function(env, global, jsCallback, argc, argv, &result);
}

napi_value GenerateStream(napi_env env, napi_callback_info info) {
    size_t argc = 4;
    napi_value args[4] = {nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);

    if (argc < 1 || args[0] == nullptr) {
        napi_throw_error(env, nullptr, "generateStream requires a prompt");
        return nullptr;
    }
    size_t callbackIndex = argc >= 4 && args[3] != nullptr ? 3 : 2;
    if (argc <= callbackIndex || args[callbackIndex] == nullptr) {
        napi_throw_error(env, nullptr, "generateStream requires an onChunk callback");
        return nullptr;
    }

    napi_valuetype callbackType = napi_undefined;
    napi_typeof(env, args[callbackIndex], &callbackType);
    if (callbackType != napi_function) {
        napi_throw_error(env, nullptr, "generateStream onChunk must be a function");
        return nullptr;
    }

    auto* streamWork = new StreamWork();
    streamWork->env = env;
    streamWork->prompt = ReadString(env, args[0]);
    streamWork->sampling = ReadSamplingConfig(env, args, argc, 1, 64, callbackIndex == 3 ? 2 : argc);

    napi_value promise = nullptr;
    napi_create_promise(env, &streamWork->deferred, &promise);

    napi_value resourceName = nullptr;
    napi_create_string_utf8(env, "mnnGenerateStream", NAPI_AUTO_LENGTH, &resourceName);
    napi_status tsfnStatus = napi_create_threadsafe_function(
        env,
        args[callbackIndex],
        nullptr,
        resourceName,
        0,
        1,
        nullptr,
        nullptr,
        nullptr,
        CallStreamChunk,
        &streamWork->callback);

    if (tsfnStatus != napi_ok) {
        delete streamWork;
        napi_throw_error(env, nullptr, "generateStream failed to create threadsafe function");
        return nullptr;
    }

    napi_create_async_work(
        env,
        nullptr,
        resourceName,
        [](napi_env, void* data) {
            auto* work = static_cast<StreamWork*>(data);
            work->output = g_runner.generateStreaming(
                work->prompt,
                work->sampling,
                [work](const std::string& chunk) {
                    if (chunk.empty()) {
                        return;
                    }
                    auto* streamChunk = new StreamChunk{chunk,
                        work->sampling.performanceTrace ? StreamClock::now() : StreamClock::time_point{}};
                    if (napi_call_threadsafe_function(work->callback, streamChunk, napi_tsfn_nonblocking) != napi_ok) {
                        delete streamChunk;
                    }
                },
                work->error);
        },
        [](napi_env env, napi_status, void* data) {
            auto* work = static_cast<StreamWork*>(data);
            if (!work->error.empty()) {
                napi_value err = MakeString(env, work->error);
                napi_reject_deferred(env, work->deferred, err);
            } else {
                napi_value result = MakeGenerationResult(env, work->output);
                napi_resolve_deferred(env, work->deferred, result);
            }
            napi_release_threadsafe_function(work->callback, napi_tsfn_release);
            napi_delete_async_work(env, work->work);
            delete work;
        },
        streamWork,
        &streamWork->work);

    napi_queue_async_work(env, streamWork->work);
    return promise;
}

napi_value GenerateRawPromptStream(napi_env env, napi_callback_info info) {
    size_t argc = 5;
    napi_value args[5] = {nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);

    if (argc < 1 || args[0] == nullptr) {
        napi_throw_error(env, nullptr, "generateRawPromptStream requires a prompt");
        return nullptr;
    }
    size_t callbackIndex = argc >= 5 && args[4] != nullptr ? 4 : 3;
    if (argc <= callbackIndex || args[callbackIndex] == nullptr) {
        napi_throw_error(env, nullptr, "generateRawPromptStream requires an onChunk callback");
        return nullptr;
    }

    napi_valuetype callbackType = napi_undefined;
    napi_typeof(env, args[callbackIndex], &callbackType);
    if (callbackType != napi_function) {
        napi_throw_error(env, nullptr, "generateRawPromptStream onChunk must be a function");
        return nullptr;
    }

    auto* streamWork = new StreamWork();
    streamWork->env = env;
    streamWork->prompt = ReadString(env, args[0]);
    streamWork->sampling = ReadSamplingConfig(env, args, argc, 1, 64, callbackIndex == 4 ? 3 : argc);
    if (argc >= 3 && args[2] != nullptr) {
        napi_valuetype endWithType = napi_undefined;
        napi_typeof(env, args[2], &endWithType);
        if (endWithType == napi_string) {
            streamWork->endWith = ReadString(env, args[2]);
        }
    }

    napi_value promise = nullptr;
    napi_create_promise(env, &streamWork->deferred, &promise);

    napi_value resourceName = nullptr;
    napi_create_string_utf8(env, "mnnGenerateRawPromptStream", NAPI_AUTO_LENGTH, &resourceName);
    napi_status tsfnStatus = napi_create_threadsafe_function(
        env,
        args[callbackIndex],
        nullptr,
        resourceName,
        0,
        1,
        nullptr,
        nullptr,
        nullptr,
        CallStreamChunk,
        &streamWork->callback);

    if (tsfnStatus != napi_ok) {
        delete streamWork;
        napi_throw_error(env, nullptr, "generateRawPromptStream failed to create threadsafe function");
        return nullptr;
    }

    napi_create_async_work(
        env,
        nullptr,
        resourceName,
        [](napi_env, void* data) {
            auto* work = static_cast<StreamWork*>(data);
            work->output = g_runner.generateRawPromptStreaming(
                work->prompt,
                work->sampling,
                work->endWith,
                [work](const std::string& chunk) {
                    if (chunk.empty()) {
                        return;
                    }
                    auto* streamChunk = new StreamChunk{chunk,
                        work->sampling.performanceTrace ? StreamClock::now() : StreamClock::time_point{}};
                    if (napi_call_threadsafe_function(work->callback, streamChunk, napi_tsfn_nonblocking) != napi_ok) {
                        delete streamChunk;
                    }
                },
                work->error);
        },
        [](napi_env env, napi_status, void* data) {
            auto* work = static_cast<StreamWork*>(data);
            if (!work->error.empty()) {
                napi_value err = MakeString(env, work->error);
                napi_reject_deferred(env, work->deferred, err);
            } else {
                napi_value result = MakeGenerationResult(env, work->output);
                napi_resolve_deferred(env, work->deferred, result);
            }
            napi_release_threadsafe_function(work->callback, napi_tsfn_release);
            napi_delete_async_work(env, work->work);
            delete work;
        },
        streamWork,
        &streamWork->work);

    napi_queue_async_work(env, streamWork->work);
    return promise;
}

napi_value GenerateChatStream(napi_env env, napi_callback_info info) {
    size_t argc = 5;
    napi_value args[5] = {nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);

    if (argc < 1 || args[0] == nullptr) {
        napi_throw_error(env, nullptr, "generateChatStream requires chat messages");
        return nullptr;
    }
    size_t callbackIndex = argc >= 4 && args[3] != nullptr ? 3 : 2;
    if (argc <= callbackIndex || args[callbackIndex] == nullptr) {
        napi_throw_error(env, nullptr, "generateChatStream requires an onChunk callback");
        return nullptr;
    }

    napi_valuetype callbackType = napi_undefined;
    napi_typeof(env, args[callbackIndex], &callbackType);
    if (callbackType != napi_function) {
        napi_throw_error(env, nullptr, "generateChatStream onChunk must be a function");
        return nullptr;
    }

    auto* streamWork = new StreamWork();
    streamWork->env = env;
    streamWork->useChatMessages = true;
    streamWork->sampling = ReadSamplingConfig(env, args, argc, 1, 64, callbackIndex == 3 ? 2 : argc);

    std::string readError;
    if (!ReadChatMessages(env, args[0], streamWork->chatMessages, readError)) {
        delete streamWork;
        napi_throw_error(env, nullptr, readError.c_str());
        return nullptr;
    }

    bool backgroundTitle = false;
    if (argc > 4) napi_get_value_bool(env, args[4], &backgroundTitle);
    if (backgroundTitle) {
        std::lock_guard<std::mutex> lock(g_titleMutex);
        if (g_titleCancellation != nullptr) {
            delete streamWork;
            napi_throw_error(env, nullptr, "a title task is already running");
            return nullptr;
        }
        streamWork->sampling.maxNewTokens = std::min(streamWork->sampling.maxNewTokens, 48);
        streamWork->titleCancellation = std::make_shared<std::atomic_bool>(false);
        g_titleCancellation = streamWork->titleCancellation;
    }

    napi_value promise = nullptr;
    napi_create_promise(env, &streamWork->deferred, &promise);

    napi_value resourceName = nullptr;
    napi_create_string_utf8(env, "mnnGenerateChatStream", NAPI_AUTO_LENGTH, &resourceName);
    napi_create_threadsafe_function(
        env,
        args[callbackIndex],
        nullptr,
        resourceName,
        0,
        1,
        nullptr,
        nullptr,
        nullptr,
        CallStreamChunk,
        &streamWork->callback);

    napi_create_async_work(
        env,
        nullptr,
        resourceName,
        [](napi_env, void* data) {
            auto* work = static_cast<StreamWork*>(data);
            work->output = g_runner.generateChatStreaming(
                work->chatMessages,
                work->sampling,
                [work](const std::string& chunk) {
                    if (chunk.empty()) {
                        return;
                    }
                    auto* streamChunk = new StreamChunk{chunk,
                        work->sampling.performanceTrace ? StreamClock::now() : StreamClock::time_point{}};
                    if (napi_call_threadsafe_function(work->callback, streamChunk, napi_tsfn_nonblocking) != napi_ok) {
                        delete streamChunk;
                    }
                },
                work->error, work->titleCancellation.get());
        },
        [](napi_env env, napi_status, void* data) {
            auto* work = static_cast<StreamWork*>(data);
            if (!work->error.empty()) {
                napi_value err = MakeString(env, work->error);
                napi_reject_deferred(env, work->deferred, err);
            } else {
                napi_value result = MakeGenerationResult(env, work->output);
                napi_resolve_deferred(env, work->deferred, result);
            }
            if (work->titleCancellation != nullptr) {
                std::lock_guard<std::mutex> lock(g_titleMutex);
                if (g_titleCancellation == work->titleCancellation) g_titleCancellation.reset();
            }
            napi_release_threadsafe_function(work->callback, napi_tsfn_release);
            napi_delete_async_work(env, work->work);
            delete work;
        },
        streamWork,
        &streamWork->work);

    napi_queue_async_work(env, streamWork->work);
    return promise;
}

napi_value GenerateImageChatStream(napi_env env, napi_callback_info info) {
    size_t argc = 5;
    napi_value args[5] = {nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    const size_t callbackIndex = 4;
    if (argc < 5) {
        napi_throw_error(env, nullptr, "generateImageChatStream requires messages, image payloads and a callback");
        return nullptr;
    }

    napi_valuetype callbackType = napi_undefined;
    napi_typeof(env, args[callbackIndex], &callbackType);
    if (callbackType != napi_function) {
        napi_throw_error(env, nullptr, "generateImageChatStream onChunk must be a function");
        return nullptr;
    }

    auto* streamWork = new StreamWork();
    streamWork->env = env;
    streamWork->useChatMessages = true;
    streamWork->useImage = true;
    streamWork->sampling = ReadSamplingConfig(env, args, argc, 2, 64, 3);

    std::string readError;
    if (!ReadChatMessages(env, args[0], streamWork->chatMessages, readError)) {
        delete streamWork;
        napi_throw_error(env, nullptr, readError.c_str());
        return nullptr;
    }

    if (!ReadImageList(env, args[1], streamWork->images, readError) || streamWork->images.empty()) {
        if (readError.empty()) readError = "image payloads are empty";
        delete streamWork;
        napi_throw_error(env, nullptr, readError.c_str());
        return nullptr;
    }

    napi_value promise = nullptr;
    napi_create_promise(env, &streamWork->deferred, &promise);

    napi_value resourceName = nullptr;
    napi_create_string_utf8(env, "mnnGenerateImageChatStream", NAPI_AUTO_LENGTH, &resourceName);
    napi_create_threadsafe_function(
        env,
        args[callbackIndex],
        nullptr,
        resourceName,
        0,
        1,
        nullptr,
        nullptr,
        nullptr,
        CallStreamChunk,
        &streamWork->callback);

    napi_create_async_work(
        env,
        nullptr,
        resourceName,
        [](napi_env, void* data) {
            auto* work = static_cast<StreamWork*>(data);
            work->output = g_runner.generateImageChatStreaming(
                work->chatMessages,
                work->images,
                work->sampling,
                [work](const std::string& chunk) {
                    if (chunk.empty()) {
                        return;
                    }
                    auto* streamChunk = new StreamChunk{chunk,
                        work->sampling.performanceTrace ? StreamClock::now() : StreamClock::time_point{}};
                    if (napi_call_threadsafe_function(work->callback, streamChunk, napi_tsfn_nonblocking) != napi_ok) {
                        delete streamChunk;
                    }
                },
                work->error);
        },
        [](napi_env env, napi_status, void* data) {
            auto* work = static_cast<StreamWork*>(data);
            if (!work->error.empty()) {
                napi_value err = MakeString(env, work->error);
                napi_reject_deferred(env, work->deferred, err);
            } else {
                napi_value result = MakeGenerationResult(env, work->output);
                napi_resolve_deferred(env, work->deferred, result);
            }
            napi_release_threadsafe_function(work->callback, napi_tsfn_release);
            napi_delete_async_work(env, work->work);
            delete work;
        },
        streamWork,
        &streamWork->work);

    napi_queue_async_work(env, streamWork->work);
    return promise;
}

napi_value Reset(napi_env env, napi_callback_info info) {
    g_runner.reset();
    napi_value result = nullptr;
    napi_get_undefined(env, &result);
    return result;
}

napi_value StopGeneration(napi_env env, napi_callback_info info) {
    g_runner.requestStop();
    napi_value result = nullptr;
    napi_get_undefined(env, &result);
    return result;
}

napi_value SetDiagnosticLogging(napi_env env, napi_callback_info info) {
    size_t argc = 1;
    napi_value args[1] = {nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    bool enabled = false;
    if (argc != 1 || napi_get_value_bool(env, args[0], &enabled) != napi_ok) {
        napi_throw_type_error(env, nullptr, "Expected a boolean");
        return nullptr;
    }
    napi_value result = nullptr;
    napi_get_boolean(env, MnnLlmRunner::setDiagnosticLogging(enabled), &result);
    return result;
}

napi_value IsLoaded(napi_env env, napi_callback_info info) {
    napi_value result = nullptr;
    napi_get_boolean(env, g_runner.isLoaded(), &result);
    return result;
}

napi_value LayaLoadAsync(napi_env env, napi_callback_info info) {
    size_t argc = 3;
    napi_value args[3] = {nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    if (argc < 2) {
        napi_throw_type_error(env, nullptr, "Expected model and tokenizer paths");
        return nullptr;
    }
    int32_t threads = 4;
    if (!ReadThreadCount(env, args, argc, 2, threads)) return nullptr;
    auto* work = new LayaDecisionWork();
    work->modelPath = ReadString(env, args[0]);
    work->tokenizerPath = ReadString(env, args[1]);
    work->threads = threads;
    napi_value promise = nullptr;
    napi_create_promise(env, &work->deferred, &promise);
    napi_value resourceName = MakeString(env, "layaLoadAsync");
    napi_create_async_work(env, nullptr, resourceName,
        [](napi_env, void* data) {
            auto* work = static_cast<LayaDecisionWork*>(data);
            try {
                PrepareMnnCpuCapacity();
                const int threads = loadLayaDecision(work->modelPath, work->tokenizerPath, work->threads);
                work->output = "{\"session_threads\":" + std::to_string(threads) + "}";
            }
            catch (const std::exception& error) { work->error = error.what(); }
        },
        [](napi_env env, napi_status, void* data) {
            auto* work = static_cast<LayaDecisionWork*>(data);
            napi_value result = MakeString(env, work->output);
            if (work->error.empty()) napi_resolve_deferred(env, work->deferred, result);
            else napi_reject_deferred(env, work->deferred, MakeString(env, work->error));
            napi_delete_async_work(env, work->work);
            delete work;
        }, work, &work->work);
    napi_queue_async_work(env, work->work);
    return promise;
}

napi_value LayaDecideAsync(napi_env env, napi_callback_info info) {
    size_t argc = 6;
    napi_value args[6] = {nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    bool isArray = false;
    if (argc != 6 || napi_is_array(env, args[5], &isArray) != napi_ok || !isArray) {
        napi_throw_type_error(env, nullptr, "Expected model, tokenizer, state, type, question, and options");
        return nullptr;
    }
    auto* work = new LayaDecisionWork();
    work->modelPath = ReadString(env, args[0]);
    work->tokenizerPath = ReadString(env, args[1]);
    work->state = ReadString(env, args[2]);
    work->type = ReadString(env, args[3]);
    work->instruction = ReadString(env, args[4]);
    uint32_t length = 0;
    napi_get_array_length(env, args[5], &length);
    for (uint32_t index = 0; index < length; ++index) {
        napi_value value = nullptr;
        napi_get_element(env, args[5], index, &value);
        work->options.push_back(ReadString(env, value));
    }
    napi_value promise = nullptr;
    napi_create_promise(env, &work->deferred, &promise);
    napi_value resourceName = MakeString(env, "layaDecideAsync");
    napi_create_async_work(env, nullptr, resourceName,
        [](napi_env, void* data) {
            auto* work = static_cast<LayaDecisionWork*>(data);
            try {
                work->output = runLayaDecision(work->modelPath, work->tokenizerPath, work->state,
                    work->type, work->instruction, work->options);
            } catch (const std::exception& error) {
                work->error = error.what();
            }
        },
        [](napi_env env, napi_status, void* data) {
            auto* work = static_cast<LayaDecisionWork*>(data);
            if (work->error.empty()) napi_resolve_deferred(env, work->deferred, MakeString(env, work->output));
            else napi_reject_deferred(env, work->deferred, MakeString(env, work->error));
            napi_delete_async_work(env, work->work);
            delete work;
        }, work, &work->work);
    napi_queue_async_work(env, work->work);
    return promise;
}

napi_value LayaReleaseAsync(napi_env env, napi_callback_info info) {
    auto* work = new LayaReleaseWork();
    napi_value promise = nullptr;
    napi_create_promise(env, &work->deferred, &promise);
    napi_value resourceName = MakeString(env, "layaReleaseAsync");
    napi_create_async_work(env, nullptr, resourceName,
        [](napi_env, void*) { releaseLayaDecision(); },
        [](napi_env env, napi_status, void* data) {
            auto* work = static_cast<LayaReleaseWork*>(data);
            napi_value result = nullptr;
            napi_get_undefined(env, &result);
            napi_resolve_deferred(env, work->deferred, result);
            napi_delete_async_work(env, work->work);
            delete work;
        }, work, &work->work);
    napi_queue_async_work(env, work->work);
    return promise;
}

napi_value CancelTitleGeneration(napi_env env, napi_callback_info) {
    std::lock_guard<std::mutex> lock(g_titleMutex);
    if (g_titleCancellation != nullptr) g_titleCancellation->store(true);
    napi_value result = nullptr;
    napi_get_undefined(env, &result);
    return result;
}

struct RerankerWork {
    napi_async_work work = nullptr;
    napi_deferred deferred = nullptr;
    std::string operation, config, query, error;
    int threads = 6, tokens = 2048;
    uint64_t epoch = 0;
    std::vector<std::string> documents;
    std::vector<float> scores;
};

napi_value RerankerAsync(napi_env env, napi_callback_info info) {
    size_t argc = 6;
    napi_value args[6] = {};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    if (argc != 6) { napi_throw_type_error(env, nullptr, "Invalid reranker arguments"); return nullptr; }
    auto* work = new RerankerWork();
    work->epoch = rerankerEpoch();
    work->operation = ReadString(env, args[0]);
    work->config = ReadString(env, args[1]);
    napi_get_value_int32(env, args[2], &work->threads);
    napi_get_value_int32(env, args[3], &work->tokens);
    work->query = ReadString(env, args[4]);
    uint32_t length = 0;
    napi_get_array_length(env, args[5], &length);
    for (uint32_t i = 0; i < length; i++) {
        napi_value item = nullptr;
        napi_get_element(env, args[5], i, &item);
        work->documents.push_back(ReadString(env, item));
    }
    napi_value promise = nullptr;
    napi_create_promise(env, &work->deferred, &promise);
    napi_create_async_work(env, nullptr, MakeString(env, "rerankerAsync"),
        [](napi_env, void* data) {
            auto* w = static_cast<RerankerWork*>(data);
            try {
                if (w->operation == "load") loadReranker(w->config, w->threads, w->tokens);
                else if (w->operation == "score") w->scores = scoreReranker(w->query, w->documents, w->epoch);
                else if (w->operation == "release") releaseReranker();
                else throw std::runtime_error("Unknown reranker operation");
            } catch (const std::exception& e) { w->error = e.what(); }
        },
        [](napi_env env, napi_status status, void* data) {
            auto* w = static_cast<RerankerWork*>(data);
            if (status != napi_ok && w->error.empty()) w->error = "Reranker task failed";
            if (!w->error.empty()) {
                napi_value error = nullptr;
                napi_create_error(env, nullptr, MakeString(env, w->error), &error);
                napi_reject_deferred(env, w->deferred, error);
            } else {
                napi_value result = nullptr;
                napi_create_array_with_length(env, w->scores.size(), &result);
                for (size_t i = 0; i < w->scores.size(); i++) {
                    napi_value score = nullptr;
                    napi_create_double(env, w->scores[i], &score);
                    napi_set_element(env, result, i, score);
                }
                napi_resolve_deferred(env, w->deferred, result);
            }
            napi_delete_async_work(env, w->work);
            delete w;
        }, work, &work->work);
    napi_queue_async_work(env, work->work);
    return promise;
}

napi_value RerankerCancel(napi_env env, napi_callback_info) {
    cancelReranker();
    napi_value result = nullptr;
    napi_get_undefined(env, &result);
    return result;
}

napi_value ModelThreadInfo(napi_env env, napi_callback_info) {
    // Cached under each model's lifecycle lock when loading finishes. Sampling
    // must not wait for an active generation or create another CPU backend.
    const int maximum = MnnCpuThreadLimit();
    const std::string json = "{\"runtimeLibrarySha256\":\"" MNN_LIBRARY_SHA256 "\",\"maxThreads\":" + std::to_string(maximum) + ",\"chat\":{\"requested\":" + std::to_string(g_runner.requestedThreads()) +
        ",\"actual\":" + std::to_string(g_runner.actualCpuThreads()) +
        "},\"rerank\":{\"requested\":" + std::to_string(rerankerRequestedThreads()) +
        ",\"actual\":" + std::to_string(rerankerActualCpuThreads()) + "}}";
    return MakeString(env, json);
}

static napi_value Init(napi_env env, napi_value exports) {
    RegisterEmbeddingApi(env, exports);
    napi_property_descriptor desc[] = {
        {"modelThreadInfo", nullptr, ModelThreadInfo, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"rerankerAsync", nullptr, RerankerAsync, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"rerankerCancel", nullptr, RerankerCancel, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"layaLoadAsync", nullptr, LayaLoadAsync, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"layaDecideAsync", nullptr, LayaDecideAsync, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"layaReleaseAsync", nullptr, LayaReleaseAsync, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"loadModel", nullptr, LoadModel, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"loadModelAsync", nullptr, LoadModelAsync, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"generate", nullptr, Generate, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"generateAsync", nullptr, GenerateAsync, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"generateStream", nullptr, GenerateStream, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"generateRawPromptStream", nullptr, GenerateRawPromptStream, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"generateChatStream", nullptr, GenerateChatStream, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"prepareChatInput", nullptr, PrepareChatInput, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"generateImageChatStream", nullptr, GenerateImageChatStream, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"cancelTitleGeneration", nullptr, CancelTitleGeneration, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"stopGeneration", nullptr, StopGeneration, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"reset", nullptr, Reset, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"isLoaded", nullptr, IsLoaded, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"setDiagnosticLogging", nullptr, SetDiagnosticLogging, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"mnnRuntimeVersion", nullptr, MnnRuntimeVersion, nullptr, nullptr, nullptr, napi_default, nullptr},
    };
    napi_define_properties(env, exports, sizeof(desc) / sizeof(desc[0]), desc);
    DefineH2oBindings(env, exports);
    return exports;
}

static napi_module entryModule = {
    1,
    0,
    nullptr,
    Init,
    "entry",
    nullptr,
    {0},
};

} // namespace

extern "C" __attribute__((constructor)) void RegisterEntryModule() {
    napi_module_register(&entryModule);
}

#include "mnn_llm_runner.h"
#include <chrono>
#include "generation_stream.h"
#include "mnn_cpu_capacity.h"

#include <algorithm>
#include <cctype>
#include <cerrno>
#include <cstdio>
#include <fstream>
#include <functional>
#include <ostream>
#include <regex>
#include <sstream>

#include <llm/llm.hpp>

using MNN::Transformer::Llm;
using MNN::Transformer::LlmStatus;
using MNN::Transformer::MultimodalPrompt;
using MNN::Transformer::PromptImagePart;

namespace {

std::mutex diagnosticMutex;
bool diagnosticLoggingEnabled = false;
constexpr const char* diagnosticPath = "/data/storage/el2/base/haps/entry/files/raw_output_debug.txt";

class ScopedThinkingTemplate {
public:
    ScopedThinkingTemplate(Llm* llm, int mode) : llm_(mode >= 0 ? llm : nullptr) {
        if (llm_ == nullptr) return;
        originalConfig_ = llm_->dump_config();
        llm_->set_config(mode == 0 ? R"({"jinja":{"context":{"enable_thinking":false}}})"
                                   : R"({"jinja":{"context":{"enable_thinking":true}}})");
    }

    ~ScopedThinkingTemplate() {
        if (llm_ == nullptr) return;
        // set_config merges objects: clear the temporary context before restoring
        // it, including models whose original context had no thinking option.
        llm_->set_config(R"({"jinja":{"context":null}})");
        llm_->set_config(originalConfig_);
    }

private:
    Llm* llm_;
    std::string originalConfig_;
};

void ResetForGeneration(Llm* llm) {
    llm->reset();
    // reset() clears history, but retains USER_CANCEL. Newer MNN response()
    // overloads check that status before generate_init() can reset it.
    // This runs under the runner mutex, after the previous response returned.
    auto* context = const_cast<MNN::Transformer::LlmContext*>(llm->getContext());
    if (context != nullptr && context->status == LlmStatus::USER_CANCEL) {
        context->status = LlmStatus::RUNNING;
    }
    if (context != nullptr) context->prompt_len = 0;
}

bool CancelGenerationIfRequested(Llm* llm, const std::atomic_bool& requested) {
    if (!requested.load()) {
        return false;
    }
    // MNN 3.6 exposes cancellation through its context but no public setter.
    // Only mutate it on the inference thread, never from requestStop(). Let
    // response() return normally: this Runtime is built with -fno-exceptions,
    // so throwing through it skips ExecutorScope cleanup and retains memory.
    auto* context = const_cast<MNN::Transformer::LlmContext*>(llm->getContext());
    if (context != nullptr) {
        context->status = LlmStatus::USER_CANCEL;
    }
    return true;
}

std::string TemplatedOutputPrefix(Llm* llm, const std::string& prompt) {
    static const std::regex disabled("\"use_template\"\\s*:\\s*false");
    return AssistantOutputPrefix(std::regex_search(llm->dump_config(), disabled)
        ? prompt : llm->apply_chat_template(prompt));
}

std::string MapStopReason(LlmStatus status) {
    switch (status) {
        case LlmStatus::NORMAL_FINISHED:
            return "eos";
        case LlmStatus::MAX_TOKENS_FINISHED:
            return "max_tokens";
        case LlmStatus::USER_CANCEL:
            return "user_stop";
        case LlmStatus::TIMEOUT:
            return "timeout";
        case LlmStatus::INTERNAL_ERROR:
            return "internal_error";
        default:
            return "unknown";
    }
}

int TokenCount(Llm* llm, const std::string& text) {
    if (llm == nullptr || text.empty()) {
        return 0;
    }
    return static_cast<int>(llm->tokenizer_encode(text).size());
}

std::string BuildSamplingConfigProperties(const MnnLlmRunner::SamplingConfig& sampling) {
    std::ostringstream config;
    config << "\"max_new_tokens\":" << sampling.maxNewTokens << ","
           << "\"reuse_kv\":false,"
           << "\"sampler_type\":\"mixed\","
           << "\"mixed_samplers\":" << (sampling.temperature <= 0.0f
               ? "[\"penalty\",\"greedy\"]," : "[\"penalty\",\"topK\",\"topP\",\"temperature\"],")
           // Keep zero-temperature handling in the caller: MNN's probability
           // samplers require positive temperature, while greedy needs none.
           << "\"temperature\":" << (sampling.temperature <= 0.0f ? 1.0f : sampling.temperature) << ","
           << "\"top_k\":" << sampling.topK << ","
           << "\"top_p\":" << sampling.topP << ","
           << "\"repetition_penalty\":" << sampling.repetitionPenalty << ","
           << "\"presence_penalty\":" << sampling.presencePenalty << ","
           << "\"frequency_penalty\":" << sampling.frequencyPenalty << ","
           << "\"penalty_window\":" << sampling.penaltyWindow << ","
           << "\"async\":false";
    return config.str();
}

std::string BuildRuntimeConfig(int threadNum, const MnnLlmRunner::SamplingConfig& sampling) {
    const int maxAllTokens = std::max(2048, sampling.maxNewTokens + 2048);
    std::ostringstream config;
    config << "{"
           << "\"tmp_path\":\"tmp\","
           << "\"backend_type\":\"cpu\","
           << "\"thread_num\":" << threadNum << ","
           << "\"mllm\":{\"thread_num\":" << threadNum << "},"
           << "\"precision\":\"low\","
           << "\"memory\":\"low\","
           << BuildSamplingConfigProperties(sampling) << ","
           << "\"max_all_tokens\":" << maxAllTokens << ","
           << "\"prompt_cache\":false"
           << "}";
    return config.str();
}

std::string LegacyVisionConfig(const std::string& modelConfig) {
    // The pinned MNN fallback infers 14px patches for legacy Gemma 4 exports.
    // Supply the export's 16px patch size without overriding explicit descriptors.
    static const std::regex model(R"("model_type"\s*:\s*"gemma4")");
    static const std::regex visual(R"("is_visual"\s*:\s*true)");
    if (std::regex_search(modelConfig, model) && std::regex_search(modelConfig, visual) &&
        modelConfig.find("\"vision_processor\"") == std::string::npos) {
        return R"({"vision_processor":{"type":"padded_patches","patch_size":16}})";
    }
    return "{}";
}

std::string BuildGenerationConfig(const MnnLlmRunner::SamplingConfig& sampling) {
    return "{" + BuildSamplingConfigProperties(sampling) + "}";
}

void DumpRawPromptDebug(
    const std::string& prompt,
    const std::string& output,
    const MnnLlmRunner::SamplingConfig& sampling,
    const MnnLlmRunner::GenerationResult& result,
    const Llm* llm) {
    std::lock_guard<std::mutex> lock(diagnosticMutex);
    if (!diagnosticLoggingEnabled) return;
    std::ofstream dump(diagnosticPath, std::ios::out | std::ios::trunc);
    if (!dump.good()) {
        return;
    }

    const auto* context = llm == nullptr ? nullptr : llm->getContext();
    dump << "=== SAMPLING ===\n";
    dump << "requested_max_new_tokens=" << sampling.maxNewTokens << "\n";
    dump << "temperature=" << sampling.temperature << "\n";
    dump << "top_p=" << sampling.topP << "\n";
    dump << "top_k=" << sampling.topK << "\n";
    dump << "repetition_penalty=" << sampling.repetitionPenalty << "\n";
    dump << "frequency_penalty=" << sampling.frequencyPenalty << "\n";
    dump << "presence_penalty=" << sampling.presencePenalty << "\n";
    dump << "penalty_window=" << sampling.penaltyWindow << "\n";
    dump << "end_with_context=" << (context == nullptr ? "" : context->end_with) << "\n";
    dump << "context_status=" << (context == nullptr ? -1 : static_cast<int>(context->status)) << "\n";
    dump << "context_output_tokens="
         << (context == nullptr ? 0 : static_cast<int>(context->output_tokens.size())) << "\n";
    dump << "input_prompt_tokens=" << result.inputTokens << "\n\n";

    dump << "=== PROMPT ===\n" << prompt << "\n\n";
    dump << "=== RAW OUTPUT (" << output.size() << " chars, "
         << result.generatedTokens << " tokens, stop=" << result.stopReason << ") ===\n"
         << output << "\n";
    dump << "=== END ===\n";
}

std::string ImageKey(size_t index) {
    return "image_" + std::to_string(index);
}

MultimodalPrompt MakeImagePrompt(const std::string& text, const std::vector<MnnLlmRunner::ImageData>& images) {
    MultimodalPrompt prompt;
    prompt.prompt_template = text;
    for (size_t index = 0; index < images.size(); ++index) {
        const auto& image = images[index];
        auto tensor = MNN::Express::_Input({image.height, image.width, 3}, MNN::Express::NHWC, halide_type_of<uint8_t>());
        auto* data = tensor->writeMap<uint8_t>();
        if (data == nullptr) throw std::runtime_error("failed to map image tensor");
        std::copy(image.rgb.begin(), image.rgb.end(), data);
        PromptImagePart part{};
        part.image_data = tensor;
        prompt.images.emplace(ImageKey(index), part);
    }
    return prompt;
}

std::string ImagePromptForTurns(Llm* llm, const std::vector<MnnLlmRunner::ChatTurn>& messages, size_t imageCount) {
    MNN::Transformer::ChatMessages turns;
    size_t index = 0;
    for (const auto& message : messages) {
        if (message.role.empty() || message.content.empty()) continue;
        std::string content;
        if (message.imageCount && message.role != "user") return {};
        for (size_t i = 0; i < message.imageCount; ++i) {
            content += "<img>" + ImageKey(index++) + "</img>\n";
        }
        content += message.content;
        turns.emplace_back(message.role, std::move(content));
    }
    if (index != imageCount) return {};
    const auto prompt = llm->apply_chat_template(turns);
    // A template must preserve each attachment, once and in order.
    size_t cursor = 0;
    for (size_t i = 0; i < imageCount; ++i) {
        const auto marker = "<img>" + ImageKey(i) + "</img>";
        cursor = prompt.find("<img>", cursor);
        if (cursor == std::string::npos || prompt.compare(cursor, marker.size(), marker) != 0) return {};
        cursor += marker.size();
    }
    if (prompt.find("<img>", cursor) != std::string::npos || prompt.find("<audio>") != std::string::npos) return {};
    return prompt;
}

int ResolveGeneratedTokens(Llm* llm, const std::string& text, int maxNewTokens, int removedStopTokens) {
    int contextTokens = 0;
    const auto* context = llm == nullptr ? nullptr : llm->getContext();
    if (context != nullptr) {
        contextTokens = static_cast<int>(context->output_tokens.size());
    }

    if (contextTokens > 0) {
        const int adjustedContextTokens = std::max(0, contextTokens - removedStopTokens);
        if (maxNewTokens <= 0 || adjustedContextTokens <= maxNewTokens) {
            return adjustedContextTokens;
        }
    }

    const int estimatedTokens = TokenCount(llm, text);
    if (maxNewTokens > 0 && estimatedTokens > maxNewTokens) {
        return maxNewTokens;
    }
    return estimatedTokens;
}

MnnLlmRunner::GenerationResult BuildGenerationResult(
    Llm* llm,
    const std::string& text,
    int maxNewTokens) {
    MnnLlmRunner::GenerationResult result;
    result.text = text;
    const auto* context = llm == nullptr ? nullptr : llm->getContext();
    if (context == nullptr) {
        result.generatedTokensEstimated = !result.text.empty();
        result.generatedTokens = TokenCount(llm, result.text);
        return result;
    }

    result.stopReason = MapStopReason(context->status);
    result.prefillMs = context->prefill_us / 1000.0;
    result.decodeMs = context->decode_us / 1000.0;
    result.visionMs = context->vision_us / 1000.0;
    if (context->prompt_len > 0 && context->status != LlmStatus::INTERNAL_ERROR) {
        result.inputTokens = context->prompt_len;
    }
    // MNN records the terminating token but does not decode it as body text.
    // response() receives an empty end_with, so there is no synthetic suffix to trim.
    const int removedStopTokens = context->status == LlmStatus::NORMAL_FINISHED &&
        !context->output_tokens.empty() && llm->is_stop(context->output_tokens.back()) ? 1 : 0;

    const int measuredTokens = std::max(0, static_cast<int>(context->output_tokens.size()) - removedStopTokens);
    result.generatedTokensEstimated = (context->output_tokens.empty() && !result.text.empty()) ||
        (maxNewTokens > 0 && measuredTokens > maxNewTokens);
    result.generatedTokens = ResolveGeneratedTokens(llm, result.text, maxNewTokens, removedStopTokens);
    if (result.stopReason == "unknown") {
        // Some MNN builds leave the context in RUNNING after response() returns.
        // At this point errors and user cancellation have already taken separate paths,
        // so a result below the requested limit is a normal EOS/stop-sequence finish.
        result.stopReason = maxNewTokens > 0 && result.generatedTokens >= maxNewTokens
            ? "max_tokens"
            : "eos";
    }
    return result;
}

// MNN reports sampled IDs before text decoding, including sampled stop tokens.
extern "C" void TurboMnnSetTokenObserver(void (*observer)(void*, bool), void* data);

class GenerationTimer {
public:
    explicit GenerationTimer(bool trace) : trace_(trace) {}

    ~GenerationTimer() {
        if (active_) TurboMnnSetTokenObserver(nullptr, nullptr);
    }

    void start() {
        start_ = Clock::now();
        active_ = true;
        TurboMnnSetTokenObserver([](void* data, bool terminal) {
            static_cast<GenerationTimer*>(data)->recordToken(terminal);
        }, this);
    }

    void recordChunk() {
        if (!trace_ || !active_) return;
        if (timing_.chunkTimesMs.size() == maxEvents) {
            timing_.traceTruncated = true;
            return;
        }
        timing_.chunkTimesMs.push_back(elapsed());
        timing_.chunkTokenCounts.push_back(timing_.observedTokens);
    }

    void finish() {
        timing_.elapsedMs = elapsed();
        active_ = false;
        TurboMnnSetTokenObserver(nullptr, nullptr);
    }

    void attach(MnnLlmRunner::GenerationResult& result, Llm* llm) {
        const auto* context = llm->getContext();
        const int reportedTokens = context == nullptr ? -1 : static_cast<int>(context->output_tokens.size());
        timing_.tokenTimingComplete = timing_.observedTokens > 0 &&
            timing_.observedTokens + timing_.terminalTokens == reportedTokens &&
            timing_.observedTokens == result.generatedTokens && !result.generatedTokensEstimated;
        if (!timing_.tokenTimingComplete) {
            timing_.firstTokenMs = -1;
            timing_.lastTokenMs = -1;
            timing_.tokenTimesMs.clear();
        }
        if (context != nullptr) timing_.samplingMs = context->sample_us / 1000.0;
        result.timing = std::move(timing_);
    }

private:
    using Clock = std::chrono::steady_clock;
    static constexpr size_t maxEvents = 32768;

    double elapsed() const {
        return std::chrono::duration<double, std::milli>(Clock::now() - start_).count();
    }

    void recordToken(bool terminal) {
        if (terminal) {
            ++timing_.terminalTokens;
            return;
        }
        const double time = elapsed();
        if (timing_.observedTokens++ == 0) timing_.firstTokenMs = time;
        timing_.lastTokenMs = time;
        if (!trace_) return;
        if (timing_.tokenTimesMs.size() < maxEvents) timing_.tokenTimesMs.push_back(time);
        else timing_.traceTruncated = true;
    }

    bool trace_;
    bool active_ = false;
    Clock::time_point start_;
    MnnLlmRunner::GenerationTiming timing_;
};

void ApplyUserStop(MnnLlmRunner::GenerationResult& result, bool stopped) {
    if (stopped) {
        result.stopReason = "user_stop";
    }
}

} // namespace

bool MnnLlmRunner::setDiagnosticLogging(bool enabled) {
    std::lock_guard<std::mutex> lock(diagnosticMutex);
    diagnosticLoggingEnabled = enabled;
    if (enabled) return true;
    return std::remove(diagnosticPath) == 0 || errno == ENOENT;
}

MnnLlmRunner::MnnLlmRunner() = default;
MnnLlmRunner::~MnnLlmRunner() = default;

bool MnnLlmRunner::load(
    const std::string& configPath,
    int threadNum,
    const SamplingConfig& sampling,
    std::string& error) {
    std::lock_guard<std::mutex> lock(mutex_);
    kvCacheScope_.clear();
    kvCachePromptTokens_.clear();
    preparedImagePrompt_.clear();
    preparedImageTokens_.clear();
    preparedImages_.clear();
    error.clear();
    stopRequested_.store(false);

    std::ifstream configFile(configPath);
    if (!configFile.good()) {
        error = "config.json not found: " + configPath;
        return false;
    }

    std::unique_ptr<Llm> candidate(Llm::createLLM(configPath));
    if (!candidate) {
        error = "Llm::createLLM returned null";
        return false;
    }

    candidate->set_config(LegacyVisionConfig(candidate->dump_config()));
    candidate->set_config(BuildRuntimeConfig(threadNum, sampling));
    PrepareMnnCpuCapacity(candidate->dump_config());

    if (!candidate->load()) {
        error = "MNN LLM load failed";
        return false;
    }

    const int actualThreads = candidate->cpu_thread_count();
    if (actualThreads != threadNum) {
        error = "CPU runtime thread width does not match the requested configuration (requested " +
            std::to_string(threadNum) + ", actual " + std::to_string(actualThreads) + ")";
        return false;
    }
    // Mode 10 is initialized differently for reusable KV in this MNN snapshot.
    // Keep its existing runtime behavior and fall back to full prefill.
    const std::regex noReuseMode(R"config("(?:attention_mode|quant_qkv)"\s*:\s*10\s*[,}])config");
    kvReuseSupported_ = !std::regex_search(candidate->dump_config(), noReuseMode);
    llm_ = std::move(candidate);
    requestedThreads_.store(threadNum);
    actualCpuThreads_.store(actualThreads);
    return true;
}

MnnLlmRunner::PreparedChatInput MnnLlmRunner::prepareChatInput(
    const std::vector<ChatTurn>& messages, int thinkingMode, const std::vector<ImageData>& images, std::string& error) {
    std::lock_guard<std::mutex> lock(mutex_);
    preparedImagePrompt_.clear();
    preparedImageTokens_.clear();
    preparedImages_.clear();
    error.clear();
    stopRequested_.store(false);
    PreparedChatInput result;
    if (!llm_) {
        error = "model is not loaded";
        return result;
    }
    ScopedThinkingTemplate thinkingTemplate(llm_.get(), thinkingMode);
    result.modelConfig = llm_->dump_config();
    if (!images.empty()) {
        result.prompt = ImagePromptForTurns(llm_.get(), messages, images.size());
        if (!result.prompt.empty()) {
            kvCacheScope_.clear();
            ResetForGeneration(llm_.get());
            preparedImageTokens_ = llm_->tokenizer_encode(MakeImagePrompt(result.prompt, images));
            result.inputTokens = static_cast<int>(preparedImageTokens_.size());
            preparedImagePrompt_ = result.prompt;
            preparedImages_ = images;
            preparedImageThinkingMode_ = thinkingMode;
            preparedVisionUs_ = llm_->getContext()->vision_us;
        }
    } else {
        MNN::Transformer::ChatMessages usable;
        for (const auto& message : messages) {
            if (!message.role.empty() && !message.content.empty()) usable.emplace_back(message.role, message.content);
        }
        if (!usable.empty()) result.prompt = llm_->apply_chat_template(usable);
        if (!result.prompt.empty()) result.inputTokens = static_cast<int>(llm_->tokenizer_encode(result.prompt).size());
    }
    if (result.prompt.empty() || result.inputTokens <= 0) error = "model produced an empty input";
    if (stopRequested_.load()) {
        preparedImagePrompt_.clear();
        preparedImageTokens_ = {};
        preparedImages_.clear();
    }
    return result;
}

std::string MnnLlmRunner::generate(const std::string& prompt, const SamplingConfig& sampling, std::string& error) {
    std::lock_guard<std::mutex> lock(mutex_);
    preparedImagePrompt_.clear();
    preparedImageTokens_.clear();
    preparedImages_.clear();
    error.clear();

    if (!llm_) {
        error = "model is not loaded";
        return {};
    }

    if (sampling.maxNewTokens > 0) {
        llm_->set_config(BuildGenerationConfig(sampling));
    }

    ScopedThinkingTemplate thinkingTemplate(llm_.get(), sampling.thinkingMode);
    stopRequested_.store(false);
    kvCacheScope_.clear();
    ResetForGeneration(llm_.get());
    std::ostringstream output;
    llm_->response(prompt, &output, "", sampling.maxNewTokens);
    return output.str();
}

MnnLlmRunner::GenerationResult MnnLlmRunner::generateStreaming(
    const std::string& prompt,
    const SamplingConfig& sampling,
    const std::function<void(const std::string&)>& onChunk,
    std::string& error) {
    std::lock_guard<std::mutex> lock(mutex_);
    preparedImagePrompt_.clear();
    preparedImageTokens_.clear();
    preparedImages_.clear();
    error.clear();

    if (!llm_) {
        error = "model is not loaded";
        return {};
    }

    if (sampling.maxNewTokens > 0) {
        llm_->set_config(BuildGenerationConfig(sampling));
    }

    ScopedThinkingTemplate thinkingTemplate(llm_.get(), sampling.thinkingMode);
    stopRequested_.store(false);
    kvCacheScope_.clear();
    ResetForGeneration(llm_.get());
    GenerationTimer timer(sampling.performanceTrace);
    ChunkStreamBuffer buffer([&](const std::string& chunk) {
        if (!onChunk) return;
        timer.recordChunk();
        onChunk(chunk);
    }, [this]() {
        return CancelGenerationIfRequested(llm_.get(), stopRequested_);
    }, TemplatedOutputPrefix(llm_.get(), prompt));
    std::ostream output(&buffer);
    output.exceptions(std::ios::badbit | std::ios::failbit);
    timer.start();
    try {
        llm_->response(prompt, &output, "", sampling.maxNewTokens);
        output.flush();
    } catch (const std::ios_base::failure& ex) {
        if (!stopRequested_.load()) {
            error = ex.what();
            return {};
        }
    }
    timer.finish();
    const std::string rawOutput = buffer.output();
    GenerationResult result = BuildGenerationResult(llm_.get(), rawOutput, sampling.maxNewTokens);
    timer.attach(result, llm_.get());
    const bool stopped = stopRequested_.load();
    ApplyUserStop(result, stopped);
    stopRequested_.store(false);
    return result;
}

MnnLlmRunner::GenerationResult MnnLlmRunner::generateRawPromptStreaming(
    const std::string& prompt,
    const SamplingConfig& sampling,
    const std::string& /*endWith*/,
    const std::function<void(const std::string&)>& onChunk,
    std::string& error) {
    std::lock_guard<std::mutex> lock(mutex_);
    preparedImagePrompt_.clear();
    preparedImageTokens_.clear();
    preparedImages_.clear();
    error.clear();

    if (!llm_) {
        error = "model is not loaded";
        return {};
    }
    if (prompt.empty()) {
        error = "prompt is empty";
        return {};
    }

    if (sampling.maxNewTokens > 0) {
        llm_->set_config(BuildGenerationConfig(sampling));
    }

    stopRequested_.store(false);
    const std::vector<int> inputIds = llm_->tokenizer_encode(prompt);
    if (inputIds.empty()) {
        error = "tokenizer returned empty prompt";
        return {};
    }

    // Reuse only tokens from the previous verified input prompt. Generated tokens
    // can include a sampled-but-unexecuted terminator and are deliberately excluded.
    size_t reused = 0;
    auto* context = const_cast<MNN::Transformer::LlmContext*>(llm_->getContext());
    if (kvReuseSupported_ && !sampling.kvCacheScope.empty() && sampling.kvCacheScope == kvCacheScope_ &&
        llm_->getCurrentHistory() >= kvCachePromptTokens_.size() && context != nullptr &&
        context->all_seq_len >= 0 && static_cast<size_t>(context->all_seq_len) == llm_->getCurrentHistory()) {
        const size_t limit = std::min(kvCachePromptTokens_.size(), inputIds.size() - 1);
        while (reused < limit && inputIds[reused] == kvCachePromptTokens_[reused]) ++reused;
        if (reused > 0) {
            llm_->set_config("{\"reuse_kv\":true}");
            if (reused < llm_->getCurrentHistory()) llm_->eraseHistory(reused, 0);
            if (context->all_seq_len != reused) reused = 0;
            else {
                // eraseHistory() trims executed KV entries. MNN's sampling history
                // can additionally contain an unexecuted token, so align that
                // history with the exact retained prefix before sampling again.
                std::lock_guard<std::mutex> historyLock(context->mutex);
                context->history_tokens.assign(inputIds.begin(), inputIds.begin() + reused);
            }
        }
    }
    kvCacheScope_.clear();
    if (reused == 0) ResetForGeneration(llm_.get());
    const std::vector<int> delta(inputIds.begin() + reused, inputIds.end());

    GenerationTimer timer(sampling.performanceTrace);
    ChunkStreamBuffer buffer([&](const std::string& chunk) {
        if (!onChunk) return;
        timer.recordChunk();
        onChunk(chunk);
    }, [this]() {
        return CancelGenerationIfRequested(llm_.get(), stopRequested_);
    }, AssistantOutputPrefix(prompt));
    std::ostream output(&buffer);
    output.exceptions(std::ios::badbit | std::ios::failbit);
    timer.start();
    try {
        llm_->response(delta, &output, "", sampling.maxNewTokens);
        output.flush();
    } catch (const std::ios_base::failure& ex) {
        if (!stopRequested_.load()) {
            error = ex.what();
            return {};
        }
    }
    timer.finish();
    const std::string rawOutput = buffer.output();
    GenerationResult result = BuildGenerationResult(llm_.get(), rawOutput, sampling.maxNewTokens);
    timer.attach(result, llm_.get());
    const bool stopped = stopRequested_.load();
    result.inputTokens = static_cast<int>(inputIds.size());
    result.reusedInputTokens = static_cast<int>(reused);
    if (kvReuseSupported_ && !sampling.kvCacheScope.empty() && !stopped &&
        (result.stopReason == "eos" || result.stopReason == "max_tokens") &&
        llm_->getCurrentHistory() >= inputIds.size()) {
        kvCacheScope_ = sampling.kvCacheScope;
        kvCachePromptTokens_ = inputIds;
    }
    ApplyUserStop(result, stopped);
    stopRequested_.store(false);
    DumpRawPromptDebug(prompt, buffer.rawOutput(), sampling, result, llm_.get());

    return result;
}

MnnLlmRunner::GenerationResult MnnLlmRunner::generateChatStreaming(
    const std::vector<ChatTurn>& messages,
    const SamplingConfig& sampling,
    const std::function<void(const std::string&)>& onChunk,
    std::string& error,
    const std::atomic_bool* cancellation) {
    std::lock_guard<std::mutex> lock(mutex_);
    preparedImagePrompt_.clear();
    preparedImageTokens_.clear();
    preparedImages_.clear();
    error.clear();
    if (cancellation != nullptr && cancellation->load()) {
        GenerationResult cancelled;
        cancelled.stopReason = "user_stop";
        return cancelled;
    }

    if (!llm_) {
        error = "model is not loaded";
        return {};
    }

    if (messages.empty()) {
        error = "chat messages are empty";
        return {};
    }

    if (sampling.maxNewTokens > 0) {
        llm_->set_config(BuildGenerationConfig(sampling));
    }

    MNN::Transformer::ChatMessages chatMessages;
    chatMessages.reserve(messages.size());
    std::ostringstream debugPrompt;
    debugPrompt << "MNN ChatMessages\n";
    for (const auto& message : messages) {
        if (!message.role.empty() && !message.content.empty()) {
            chatMessages.emplace_back(message.role, message.content);
            debugPrompt << message.role << ":\n" << message.content << "\n\n";
        }
    }

    if (chatMessages.empty()) {
        error = "chat messages contain no usable content";
        return {};
    }

    ScopedThinkingTemplate thinkingTemplate(llm_.get(), cancellation != nullptr ? 0 : sampling.thinkingMode);
    stopRequested_.store(false);
    GenerationTimer timer(sampling.performanceTrace);
    ChunkStreamBuffer buffer([&](const std::string& chunk) {
        if (!onChunk) return;
        timer.recordChunk();
        onChunk(chunk);
    }, [this, cancellation]() {
        if (cancellation != nullptr && cancellation->load()) stopRequested_.store(true);
        return CancelGenerationIfRequested(llm_.get(), stopRequested_);
    }, AssistantOutputPrefix(llm_->apply_chat_template(chatMessages)));
    std::ostream output(&buffer);
    output.exceptions(std::ios::badbit | std::ios::failbit);
    kvCacheScope_.clear();
    ResetForGeneration(llm_.get());
    timer.start();
    try {
        if (cancellation == nullptr) {
            llm_->response(chatMessages, &output, "", sampling.maxNewTokens);
        } else {
            // Title-only prefill: use MNN's token/chunk API so cancellation can
            // be observed between chunks, before any output token is produced.
            const auto tokens = llm_->tokenizer_encode(llm_->apply_chat_template(chatMessages));
            if (tokens.empty()) {
                error = "title prompt contains no tokens";
                return {};
            }
            llm_->generate_init(&output, "");
            constexpr size_t chunkSize = 32;
            for (size_t offset = 0; offset < tokens.size(); offset += chunkSize) {
                if (CancelGenerationIfRequested(llm_.get(), *cancellation)) break;
                const auto end = std::min(offset + chunkSize, tokens.size());
                llm_->generate(std::vector<int>(tokens.begin() + offset, tokens.begin() + end), 0);
                if (llm_->getContext()->status != LlmStatus::RUNNING) break;
            }
            if (!CancelGenerationIfRequested(llm_.get(), *cancellation) &&
                llm_->getContext()->status == LlmStatus::RUNNING) {
                llm_->generate(sampling.maxNewTokens);
            }
        }
        output.flush();
    } catch (const std::ios_base::failure& ex) {
        if (!stopRequested_.load()) {
            error = ex.what();
            return {};
        }
    }
    timer.finish();
    const std::string rawOutput = buffer.output();
    GenerationResult result = BuildGenerationResult(llm_.get(), rawOutput, sampling.maxNewTokens);
    timer.attach(result, llm_.get());
    const bool stopped = stopRequested_.load() || (cancellation != nullptr && cancellation->load());
    ApplyUserStop(result, stopped);
    stopRequested_.store(false);
    if (cancellation != nullptr) result.inputTokens = -1;
    if (cancellation == nullptr) DumpRawPromptDebug(
        debugPrompt.str(),
        buffer.rawOutput(),
        sampling,
        result,
        llm_.get());
    return result;
}

MnnLlmRunner::GenerationResult MnnLlmRunner::generateImageChatStreaming(
    const std::vector<ChatTurn>& messages,
    const std::vector<ImageData>& images,
    const SamplingConfig& sampling,
    const std::function<void(const std::string&)>& onChunk,
    std::string& error) {
    std::lock_guard<std::mutex> lock(mutex_);
    error.clear();

    if (!llm_) {
        error = "model is not loaded";
        return {};
    }
    if (messages.empty()) {
        error = "chat messages are empty";
        return {};
    }
    if (images.empty()) {
        error = "invalid image payload";
        return {};
    }

    if (sampling.maxNewTokens > 0) {
        llm_->set_config(BuildGenerationConfig(sampling));
    }

    ScopedThinkingTemplate thinkingTemplate(llm_.get(), sampling.thinkingMode);
    const std::string imagePrompt = ImagePromptForTurns(llm_.get(), messages, images.size());
    if (imagePrompt.empty()) {
        error = "chat messages contain no user content";
        return {};
    }

    const bool reusePrepared = imagePrompt == preparedImagePrompt_ &&
        sampling.thinkingMode == preparedImageThinkingMode_ && !preparedImageTokens_.empty() &&
        std::equal(images.begin(), images.end(), preparedImages_.begin(), preparedImages_.end(),
            [](const ImageData& left, const ImageData& right) {
                return left.width == right.width && left.height == right.height && left.rgb == right.rgb;
            });
    auto inputIds = reusePrepared ? std::move(preparedImageTokens_) : std::vector<int>();
    preparedImagePrompt_.clear();
    preparedImages_.clear();

    stopRequested_.store(false);
    GenerationTimer timer(sampling.performanceTrace);
    ChunkStreamBuffer buffer([&](const std::string& chunk) {
        if (!onChunk) return;
        timer.recordChunk();
        onChunk(chunk);
    }, [this]() {
        return CancelGenerationIfRequested(llm_.get(), stopRequested_);
    }, AssistantOutputPrefix(imagePrompt));
    std::ostream output(&buffer);
    output.exceptions(std::ios::badbit | std::ios::failbit);
    kvCacheScope_.clear();
    ResetForGeneration(llm_.get());
    if (reusePrepared) {
        auto* context = const_cast<MNN::Transformer::LlmContext*>(llm_->getContext());
        context->vision_us = preparedVisionUs_;
    }
    const auto* contextBefore = llm_->getContext();
    const auto visionUsBefore = contextBefore == nullptr ? 0 : contextBefore->vision_us;
    timer.start();
    try {
        // The full conversation is already templated. Encoding directly avoids
        // wrapping it in another user turn through response(MultimodalPrompt).
        if (!reusePrepared) inputIds = llm_->tokenizer_encode(MakeImagePrompt(imagePrompt, images));
        if (stopRequested_.load()) {
            GenerationResult stopped;
            stopped.stopReason = "user_stop";
            return stopped;
        }
        llm_->response(inputIds, &output, "", sampling.maxNewTokens);
        output.flush();
    } catch (const std::ios_base::failure& ex) {
        if (!stopRequested_.load()) {
            error = ex.what();
            return {};
        }
    }
    const auto* contextAfter = llm_->getContext();
    const auto visionUsAfter = contextAfter == nullptr ? 0 : contextAfter->vision_us;
    const bool stopped = stopRequested_.load();
    if (!stopped && ((!reusePrepared && visionUsAfter <= visionUsBefore) || (reusePrepared && visionUsAfter <= 0))) {
        error = "MNN vision encoder did not run. Rebuild libMNN.so with LLM_SUPPORT_VISION=ON and MNN_BUILD_OPENCV=ON.";
        return {};
    }
    timer.finish();
    const std::string rawOutput = buffer.output();
    GenerationResult result = BuildGenerationResult(llm_.get(), rawOutput, sampling.maxNewTokens);
    timer.attach(result, llm_.get());
    ApplyUserStop(result, stopped);
    stopRequested_.store(false);
    return result;
}

void MnnLlmRunner::requestStop() {
    stopRequested_.store(true);
    std::unique_lock<std::mutex> lock(mutex_, std::try_to_lock);
    if (lock.owns_lock()) {
        preparedImagePrompt_.clear();
        preparedImageTokens_ = {};
        preparedImages_.clear();
    }
}

void MnnLlmRunner::reset() {
    std::lock_guard<std::mutex> lock(mutex_);
    stopRequested_.store(false);
    preparedImagePrompt_.clear();
    preparedImageTokens_.clear();
    preparedImages_.clear();
    kvCacheScope_.clear();
    kvCachePromptTokens_ = {};
    kvReuseSupported_ = false;
    llm_.reset();
    requestedThreads_.store(0);
    actualCpuThreads_.store(0);
}

bool MnnLlmRunner::isLoaded() const {
    std::lock_guard<std::mutex> lock(mutex_);
    return llm_ != nullptr;
}

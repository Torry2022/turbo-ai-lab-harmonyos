#pragma once

#include <atomic>
#include <memory>
#include <mutex>
#include <string>
#include <functional>
#include <vector>

namespace MNN {
namespace Transformer {
class Llm;
}
}

class MnnLlmRunner {
public:
    struct SamplingConfig {
        std::string kvCacheScope; // Only the foreground conversation opts into prefix reuse.
        int thinkingMode = -1; // -1 preserves the model default; 0/1 overrides this request.
        bool performanceTrace = false;
        int maxNewTokens = 256;
        double temperature = 0.6;
        double topP = 0.9;
        int topK = 40;
        double repetitionPenalty = 1.05;
        double frequencyPenalty = 0.0;
        double presencePenalty = 0.0;
        int penaltyWindow = 256;
    };

    struct ChatTurn {
        std::string role;
        std::string content;
        size_t imageCount = 0;
    };

    struct ImageData {
        std::vector<uint8_t> rgb;
        int width = 0;
        int height = 0;
    };

    struct GenerationTiming {
        double elapsedMs = -1;
        double firstTokenMs = -1;
        double lastTokenMs = -1;
        double samplingMs = -1;
        int observedTokens = 0;
        int terminalTokens = 0;
        bool tokenTimingComplete = false;
        bool traceTruncated = false;
        std::vector<double> tokenTimesMs;
        std::vector<double> chunkTimesMs;
        std::vector<int> chunkTokenCounts;
    };

    struct GenerationResult {
        std::string text;
        int generatedTokens = 0;
        int inputTokens = -1;
        int reusedInputTokens = 0;
        bool generatedTokensEstimated = false;
        double prefillMs = -1;
        double decodeMs = -1;
        double visionMs = -1;
        std::string stopReason = "unknown";
        GenerationTiming timing;
    };

    struct PreparedChatInput {
        std::string prompt;
        int inputTokens = -1;
        std::string modelConfig;
    };

    MnnLlmRunner();
    ~MnnLlmRunner();

    bool load(const std::string& configPath, int threadNum, const SamplingConfig& sampling, std::string& error);
    PreparedChatInput prepareChatInput(const std::vector<ChatTurn>& messages, int thinkingMode,
        const std::vector<ImageData>& images, std::string& error);
    std::string generate(const std::string& prompt, const SamplingConfig& sampling, std::string& error);
    GenerationResult generateStreaming(
        const std::string& prompt,
        const SamplingConfig& sampling,
        const std::function<void(const std::string&)>& onChunk,
        std::string& error);
    GenerationResult generateRawPromptStreaming(
        const std::string& prompt,
        const SamplingConfig& sampling,
        const std::string& endWith,
        const std::function<void(const std::string&)>& onChunk,
        std::string& error);
    GenerationResult generateChatStreaming(
        const std::vector<ChatTurn>& messages,
        const SamplingConfig& sampling,
        const std::function<void(const std::string&)>& onChunk,
        std::string& error,
        const std::atomic_bool* cancellation = nullptr);
    GenerationResult generateImageChatStreaming(
        const std::vector<ChatTurn>& messages,
        const std::vector<ImageData>& images,
        const SamplingConfig& sampling,
        const std::function<void(const std::string&)>& onChunk,
        std::string& error);
    void requestStop();
    void reset();
    bool isLoaded() const;
    static bool setDiagnosticLogging(bool enabled);
    int requestedThreads() const { return requestedThreads_.load(); }
    int actualCpuThreads() const { return actualCpuThreads_.load(); }

private:
    mutable std::mutex mutex_;
    std::atomic_bool stopRequested_{false};
    std::unique_ptr<MNN::Transformer::Llm> llm_;
    bool kvReuseSupported_ = false;
    std::string kvCacheScope_;
    std::vector<int> kvCachePromptTokens_;
    std::string preparedImagePrompt_;
    std::vector<int> preparedImageTokens_;
    std::vector<ImageData> preparedImages_;
    int preparedImageThinkingMode_ = -1;
    double preparedVisionUs_ = 0;
    std::atomic<int> requestedThreads_{0};
    std::atomic<int> actualCpuThreads_{0};
};

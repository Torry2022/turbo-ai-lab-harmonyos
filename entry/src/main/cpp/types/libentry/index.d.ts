// Derived from Turbo1123/turbo-ai-chat-harmonyos and subsequently modified.
// See README.md and Git history for provenance and change details.

export interface ChatTurn {
  role: string;
  content: string;
}

export type GenerationStopReason = 'eos' | 'max_tokens' | 'user_stop' | 'timeout' | 'internal_error' | 'unknown';

export interface EngineGenerationTiming {
  elapsedMs: number
  firstTokenMs?: number
  lastTokenMs?: number
  samplingMs?: number
  observedTokens: number
  terminalTokens: number
  tokenTimingComplete: boolean
  traceTruncated: boolean
  tokenTimesMs?: number[]
  chunkTimesMs?: number[]
  chunkTokenCounts?: number[]
}

export interface GenerationResult {
  engineTiming?: EngineGenerationTiming
  text: string;
  generatedTokens: number;
  inputTokens?: number;
  reusedInputTokens?: number;
  generatedTokensEstimated?: boolean;
  nativeTiming?: NativeGenerationTiming;
  stopReason: GenerationStopReason;
}

export interface NativeGenerationTiming {
  prefillMs: number;
  decodeMs: number;
  visionMs: number;
}

export interface GenerationSettings {
  performanceTrace?: boolean
  kvCacheScope?: string;
  thinkingEnabled?: boolean;
  temperature: number;
  topP: number;
  topK: number;
  repetitionPenalty: number;
}

export interface PreparedChatInput {
  prompt: string;
  inputTokens: number;
  modelConfig: string;
}

export interface ImagePayload {
  pixels: ArrayBuffer;
  width: number;
  height: number;
}
export const prepareChatInput: (turns: ChatTurn[], settings: GenerationSettings, images: ImagePayload[]) => Promise<PreparedChatInput>;

export const loadModel: (configPath: string, threadNum?: number, maxNewTokens?: number, settings?: GenerationSettings) => string;
export const loadModelAsync: (configPath: string, threadNum?: number, maxNewTokens?: number, settings?: GenerationSettings) => Promise<string>;
export const generate: (prompt: string, maxNewTokens?: number, settings?: GenerationSettings) => string;
export const generateAsync: (prompt: string, maxNewTokens?: number, settings?: GenerationSettings) => Promise<string>;
export const generateStream: (
  prompt: string,
  maxNewTokens: number,
  settings: GenerationSettings,
  onChunk: (chunk: string, dispatchDelayMs?: number) => void
) => Promise<GenerationResult>;
export const generateRawPromptStream: (
  prompt: string,
  maxNewTokens: number,
  endWith: string,
  settings: GenerationSettings,
  onChunk: (chunk: string, dispatchDelayMs?: number) => void
) => Promise<GenerationResult>;
export const generateChatStream: (
  messages: ChatTurn[],
  maxNewTokens: number,
  settings: GenerationSettings,
  onChunk: (chunk: string, dispatchDelayMs?: number) => void,
  backgroundTitle?: boolean
) => Promise<GenerationResult>;
export const cancelTitleGeneration: () => void;
export const setDiagnosticLogging: (enabled: boolean) => boolean;
export const generateImageChatStream: (
  messages: ChatTurn[],
  images: ImagePayload[],
  maxNewTokens: number,
  settings: GenerationSettings,
  onChunk: (chunk: string, dispatchDelayMs?: number) => void
) => Promise<GenerationResult>;
export const stopGeneration: () => void;
export const reset: () => void;
export const isLoaded: () => boolean;

export const layaLoadAsync: (modelPath: string, tokenizerPath: string, threads?: number) => Promise<string>;
export const layaDecideAsync: (modelPath: string, tokenizerPath: string, state: string,
  type: string, instruction: string, options: string[]) => Promise<string>;
export const layaReleaseAsync: () => Promise<void>;

export const rerankerAsync: (operation: string, config: string, threads: number, tokens: number, query: string, documents: string[]) => Promise<number[]>;
export const rerankerCancel: () => void;
export const modelThreadInfo: () => string;
export const mnnRuntimeVersion: () => string;

export const h2oLoadAsync: (config: string, threads?: number) => Promise<string>;
export const h2oReleaseAsync: () => Promise<string>;
export const h2oDecideAsync: (state: string, type: string, instruction: string, names: string[], descriptions: string[], rgba: ArrayBuffer, width: number, height: number) => Promise<string>;

export interface EmbeddingResult { vectors: number[][]; inputTokens: number; dimension: number; threads: number; }
export const embeddingAsync: (operation: string, config: string, threads: number, texts: string[]) => Promise<EmbeddingResult>;

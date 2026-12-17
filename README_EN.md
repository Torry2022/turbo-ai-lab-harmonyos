# Turbo AI Lab

> [!IMPORTANT]
> **This project is now Turbo AI Lab!**
>
> v2.6.0 also introduces the new Buddy icon and a refreshed launch screen.

[中文](README.md) | English

![License](https://img.shields.io/badge/license-Apache--2.0-blue)
![HarmonyOS](https://img.shields.io/badge/HarmonyOS-NEXT-orange)
![Runtime](https://img.shields.io/badge/runtime-MNN%20CPU-green)

![Turbo AI Lab light and dark interface poster](docs/images/hero-en.png)

**Turbo AI Lab is a local AI application for HarmonyOS NEXT** that runs and manages compatible MNN models on HarmonyOS phones, tablets, and PCs, supporting conversation, decision-making, text embeddings, and reranking. You can have text conversations and ask questions about images in the app, or access the device's models through the API and Turbo CLI to integrate local inference into your own applications and workflows. Inference runs on the device, and models can be used offline once installed.

> This version is built on MNN development snapshot [`f0b6105c`](https://github.com/alibaba/MNN/commit/f0b6105c5c7f901b1531dd4c23afa8a00b454db3). Use the build scripts described below when compiling the runtime yourself.

The project includes [MNN compatibility patches](third_party/mnn/patches/README.md) for text and streaming compatibility, model-load validation, runtime thread reporting and generation-setting updates. The build scripts apply these patches automatically.

## Table of Contents

- [Background](#background)
- [Recent Highlights](#recent-highlights)
- [System Requirements](#system-requirements)
- [Quick Start](#quick-start)
- [Features](#features)
- [Screenshots](#screenshots)
- [OpenAI-Compatible API Server](#openai-compatible-api-server)
- [Install from HAP](#install-from-hap)
- [Model Management](#model-management-1)
- [PC-side Model Download Scripts](#pc-side-model-download-scripts)
- [Model Format](#model-format)
- [Inference Backend and Performance](#inference-backend-and-performance)
- [Architecture](#architecture)
- [Native API](#native-api)
- [Testing and Debugging](#testing-and-debugging)
- [License](#license)
- [Project Origin and Evolution](#project-origin-and-evolution)
- [Acknowledgments](#acknowledgments)

## Background

Turbo AI Lab runs models locally on HarmonyOS devices through a native inference pipeline (ArkTS → N-API → MNN → CPU):

- **Native architecture**: inference directly via HarmonyOS NDK, no Android compatibility layer overhead
- **Easy model installation**: install models from the sources available in the Model Gallery, or import local model packages
- **Reusable engineering**: MNN Runtime wrapper, streaming pipeline, Markdown rendering as integration references for other HarmonyOS AI apps

The project can serve as a development and integration reference for local AI applications on HarmonyOS.

## Recent Highlights

### v2.6.4 — Streaming replies, inline math and chat titles

- **Streaming replies.** Scroll up while a reply is streaming to read earlier messages without losing your place. If generation stops during reasoning, you can still read the partial reasoning. Follow-up questions skip that unfinished turn.
- **Inline math.** Chat and shared images now render formulas with spaces inside the dollar signs, such as `$ x^2 $`. Dollar prices in the same paragraph stay in plain text.
- **Chat titles.** Automatic titles use only your first question, so the answer no longer influences the title. If the model returns only a calculation result, the question preview stays in place.

### v2.6.3 — Chat drafts, model loading and monitoring

- **Chat drafts.** Each conversation keeps its unsent text and images when you switch chats or models while the app is running. You can start typing the next question as soon as you send one. When you resend a question, your edits are preserved if the input exceeds the context window or you cancel before generation starts.
- **Model loading.** Once you switch models, an earlier installation check can no longer start a load or prompt you to download a model. Reordering models or refreshing the catalog preserves custom configuration paths.
- **Runtime status.** Monitor shows the state of each model. Use `/turbo/runtime` or Turbo CLI to check the thread count requested at load time and the actual CPU parallelism limit.

### v2.6.2 — Inference timing and decision trial improvements

- **Inference timing.** The speed test shows MNN decode speed, while chat shows the app’s output speed. Run details include time to first token (TTFT) and a timing breakdown.
- **Decision trials.** Load the selected model from the trial dialog and continue with the form you already filled in.
- **Model browsing.** Swipe across the model list to switch categories.

### v2.6.1 — Offline math typesetting and complete image sharing

- **Offline math typesetting.** Bundled MathJax supports inline and display formulas and common AMS notation.
- **Formulas in chat and share images.** Math renders in lists, tables and reasoning content. Shared images preserve wide formulas in full.
- **Preserved formula source.** Copied replies retain the LaTeX source.

### v2.6.0 — Introducing Turbo AI Lab

- **App rename.** Turbo AI Lab has a new icon and launch screen. An in-place upgrade with the same bundle ID and signing identity preserves conversations, models and settings.
- **Download source selection.** Choose a source when a model package offers alternatives.
- **Foldable layout.** Fixed page content overlapping system bars on unfolded phones.

### v2.5.1 — Model catalog refresh and chat layout fixes

- **Model catalog refresh.** Browse an updated bundled MNN catalog on first launch, even offline.
- **Chat message layout.** Answer status stays readable on narrow screens. Tap a truncated model name to see it in full.

### v2.5.0 — Offline import for all four model categories

- **Offline model import.** Choose a category on the Models page to import a compatible folder or ZIP from the device. From a computer, the Turbo CLI can transfer and register a model directory on an offline device.
- **Supported model packages.** Decision import supports Laya FP16 and MNN packages using the H2O-Lightning v1.4.2 decision format. Embedding import accepts recognized MNN text encoder packages. Reranking import supports recognized official MNN Qwen3-Reranker packages.

### v2.4.0 — Multi-turn context and conversations with multiple images

- **Keep more context in long conversations.** The app budgets context by token count, reserves room for the reply, and keeps recent complete exchanges. See the active context window on the Models page and inspect what was used for the last reply.
- **Send multiple images in one turn.** Compatible vision models receive images in selection order. Reopen a conversation to ask about a specific image. Both Chat Completions and Responses accept multiple images.
- **Copy a readable run record.** Copy plain text from an answer's run details, or export a JSON file.

### v2.3.0 — Chat image sharing, trial history and Turbo CLI

- **Control multiple devices from one computer.** Use the Turbo CLI over HDC to import chat models, load models, manage the API and run inference concurrently on multiple devices. Connect over USB or network debugging. USB works with offline devices.
- **Share conversations as images.** Select one or more turns, preview a light or dark image, then save or share it. Wide tables scroll in chat and can be exported in sections. Python code blocks retain syntax highlighting in chat and shared images.
- **Keep and compare model trials.** Browse past runs, filter by model and compare two records.
- **Recover from model load failures.** Retry from the dialog, copy diagnostics or check an interrupted load after reopening the app.

### v2.2.0 — Manage downloads and try chat models

- **Download tasks.** Check download progress from other tabs and resume unfinished downloads from the floating button after reopening the app.
- **Chat model trials.** Run the currently loaded chat model with a fixed prompt from the Models page and see time to first output, generation speed, and the app’s peak memory use.
- **Model Gallery.** Compare download sizes for H2O-Lightning-4B INT4 and INT8.

### v2.1.0 — On-device embeddings through the local API

- Run embedding models on your device to turn text into vectors for semantic search, text similarity and related applications.
- Download and load an embedding model from the Model Gallery, then provide text embeddings to other apps through the OpenAI-compatible API, with batch processing support.

### v2.0.0 — Conversation control and local inference improvements

- **Export, backup and restore.** Export conversations as Markdown or ZIP files with images. Full-history backups preserve images, every answer version and branch origins.
- **Conversation branches.** Create an independent conversation from an assistant answer, retain its history and return to the source conversation.
- **Context management and inspection.** Inspect the messages included in each answer and why others were omitted. Use the model's declared context limit to trim older complete exchanges and reserve space for the reply.
- **Multi-turn image conversations and API input.** Ask follow-up questions about the original image. The OpenAI-compatible conversation API accepts image inputs and remote image URLs.
- **KV cache and interrupted answers.** Text conversations can reuse the KV cache to speed up follow-ups. Keep generated text when a response stops, times out or reaches its output limit.
- **Run details and model management.** View and export generation settings and timings for individual replies, or retrieve run records through the API. Check loaded models and memory use, and unload models individually.
- **Downloads and resource optimization.** Resolve complete model revisions before downloading, improve file validation and failure messages, and resume interrupted downloads. Improve background task management on supported devices and reduce H2O-Lightning loading memory and storage requirements.

<details>
<summary>View v1.22.0 and earlier releases</summary>

**Decision models and runtime settings (v1.22.0)**

- Download H2O-Lightning INT8 from the Model Gallery for text and image choice, score and boolean tasks through the trial dialog or API.
- Use consistent CPU thread controls and Reload actions for chat, decision and reranking models. The range follows the device logical CPU count, capped at 16, with clear feedback on when settings take effect.
- Identify loaded models by full names and status tags, with single-line scrolling for long names and simpler decision and reranking setup.
- Fix template recognition for thinking controls, reduce state updates and parsing work while scrolling chats, and preserve document order when copying across text blocks.
- Use blue selection accents in phone navigation.

**Startup presentation (v1.21.1)**

- Brighten the background linearly and fade smoothly into the main interface.
- Use dedicated artwork in landscape windows, keeping the light ring intact and extending the light trails to both sides.

**Streaming display and legacy model compatibility (v1.21.0)**

- Reveal generated text progressively with a brief fade-in, steadier Markdown updates and stable code-block alignment.
- Coordinate phone keyboard transitions with the chat position and resume following when scrolling back to the bottom. Retain normally completed replies in subsequent context and clear the first question's draft after sending.
- Recognize supported legacy ChatML templates, filter out non-conversation models and explain known package configuration problems before downloading weights.

**Official model catalogs and thinking controls (v1.20.0)**

- Browse the official MNN conversation catalog and ModelScope Qwen3-Reranker listings, with supplemental catalogs and offline caches. Filter by capability and use two-column cards in wide windows.
- Turn deep thinking on or off for supported models, including imported models with compatible templates. Choices are saved per model and apply to the next request.
- Read model summaries based on official sources, updated and cached through a separate online file. New entries retain default descriptions until a curated summary is available.

**Image previews and multimodal chat (v1.19.0)**

- Preview images before sending and open message attachments full-screen with pinch zoom, double-tap zoom and panning.
- Preserve and clean up attachments consistently across saves, edits and interrupted copies. Fix image preprocessing for legacy Gemma 4 packages and apply the configured thread count to multimodal inference.
- Refine Model Gallery cards, filters and catalog refresh, and keep header status text scrolling during monitoring updates.

**Chat history saving and recovery (v1.18.3)**

- Complete history writes before replacing saved records and preserve existing data on failure. Recover the last selected conversation from a valid backup when the history index is missing or damaged.

**Model settings and service feedback (v1.18.2)**

- Separate reranking model management from runtime settings, with consistent section animations and pending thread-change indicators.
- Keep interface documentation available during inference, open complete API log entries and distinguish unloaded models, busy requests and service errors.

**Thread configuration and sampling fixes (v1.18.1)**

- Fix earlier model loads limiting later CPU thread counts; chat and reranking models retain their own thread settings.
- Apply sampling changes to the next request, preserve current settings when loading, and use greedy sampling at zero temperature.

**Reranking and API services (v1.18.0)**

- Add a reranking model category to import, load and release compatible Qwen3-Reranker MNN models independently, and rank candidate texts by relevance through `/v1/rerank`.
- Serve chat, decision and reranking endpoints together according to each model's readiness. Keep the API server running when models are changed or released.
- Align model list styling, simplify the service page, and provide model requirements and request examples in the usage dialogs.

**Model compatibility and runtime monitoring (v1.17.0)**

- Update MNN for newer text and multimodal models and preserve model-defined markers in streaming output.
- Show an indeterminate shimmer bar and actual loading time, and correct the image attachment badge fill in both themes.
- Add a runtime status API available during generation and use RSS consistently in the Monitor page and chat memory indicator.

**Answer versions and history search (v1.16.0)**

- Retain earlier answers when regenerating and switch versions within the bubble. Follow-up questions use the selected answer as context, and history search can locate earlier versions.
- Show compact header tags for stopped, interrupted, timed-out, or output-limited answers, retaining each version's status. Give the wide history sidebar a subtle background and rounded corners.
- Improve automatic naming with context from both ends of long questions and better English titles. Keep the chat heading and history list in sync after naming.

**Conversation naming and sidebar refinements (v1.15.0)**

- Generate titles with the loaded model when idle after the first reply. Questions and model changes take priority, and manual names are preserved.
- Refine wide-window history placement, width, spacing and rename buttons, and align the settings button with the composer while tightening message spacing on tablets and PCs.

**Chat history and on-device decisions (v1.13.0)**

- Save and manage conversations locally, retaining reply models and model-switch records.
- Use Laya for local choice, scoring, and yes/no decisions, including through `/v1/decisions`.
- Expand long drafts in place; select across Markdown blocks on API 26 or later.
- Use the official immersive phone tab bar on API 26 or later; new installations follow the system appearance.

**Navigation and model import improvements (v1.12.0)**

- Add icons to mobile navigation and sidebars, retaining descriptions in wide sidebars. Use a theme-aware blurred mobile navigation background with adjusted bottom content spacing.
- Preserve key identifiers in short names for duplicate imports. Keep unrelated controls stable during directory scans and retain the current selection and edited parameters when no models are added.

**Local model import improvements (v1.11.1)**

- Import models by selecting a folder on supported devices, alongside ZIP import and pushed-directory scanning.
- Add storage checks and stage-specific errors, and refine generated short names while preserving existing names.

**PC menus and chat interactions (v1.11.0)**

- Add Chat, Settings, and Help menus to the PC title bar, with hover switching, keyboard shortcut help, and an About dialog.
- Keep the current model name and status indicator above the chat input. Clicking the input area without a loaded model opens the model page.
- Support copying selected message text, with PC right-click copying respecting the selection. Refine send/microphone button transitions and startup presentation.
- Show an illustrated empty state and a filter reset action when no models match in the Model Gallery. See the [parameter sourcing notes (Chinese)](model-catalog/generation-defaults.md) for model defaults.

**Runtime and model compatibility (v1.10.1)**

- Expand MNN model compatibility and fix attention-mask and repeated text-request issues in some models.
- Show minimum app version requirements in the Model Gallery and prompt users to upgrade before downloading models that their version cannot run.
- Fix generation retries after cancellation and improve microphone permission error messages.
- Improve wide-window bottom layouts: scrolling pages extend to the screen edge, while the chat input and sidebar Settings button stay aligned with bottom spacing and keyboard avoidance.
- Hide bottom navigation while the phone keyboard is open and restore it when dismissed, keeping the input area clear.

**Light theme and appearance settings (v1.10.0)**

- Added Light, Dark, and System appearance options with saved preferences, retaining the original logo and launch artwork.
- Settings is accessible from the sidebar footer in wide windows or the top-left logo menu on phones. Updated page, dialog, model-tag, and metric colors, along with header and bottom-navigation spacing.
- Added transitions when switching tabs and opening or closing dialogs, including Settings. The wide-window monitor displays the model name and status on separate rows to reduce empty space below the card.

**Interface styling (v1.9.1)**

- Retained the existing page layouts while aligning button colors, text, sizes, and corner radii, with consistent input fields and parameter sliders.
- Expanded touch targets for compact actions, reserved space for code-block copy buttons, and fixed clipped refresh-state text in the Model Gallery.

</details>

## System Requirements

| Item | Recommended |
|------|-------------|
| System | HarmonyOS NEXT. The project currently uses `compatibleSdkVersion` `6.1.0(23)` and `targetSdkVersion` `6.1.1(24)` |
| Device | ARM64 HarmonyOS phone, tablet, or PC (`phone` / `tablet` / `2in1`). The emulator is not the target environment for local MNN inference in this project |
| RAM | 8 GB or more is recommended for Qwen3-4B-Instruct / Gemma-4-E2B-it. MiniCPM5-1B and other lightweight models are better suited to devices with less RAM |
| Storage | The HAP is small; model weights dominate storage. A single MNN model directory usually requires several GB |
| Network | Online downloads require access to the selected model source (ModelScope, Hugging Face or Modelers, depending on the model). Models can also be imported and run offline |

## Quick Start

**Using an AI assistant?** Give it `Torry2022/turbo-ai-lab-harmonyos` or the repository URL and point it to the [device operations guide](docs/agent-device-guide.md). The guide covers HAP installation and signing, offline model import, API access over USB, and the Turbo CLI.

> Starting with v2.0.0, this build uses `com.torry.turbochat` and installs separately from the former `com.example.gemma4mnn` app. Its existing models, conversations and settings remain in the old app. This release starts with a fresh data directory.

### 1. Install the app

Existing users can upgrade in place with the same bundle ID and a compatible signing identity to retain conversations, models and settings.

Download a HAP bundle from [Releases](https://github.com/Torry2022/turbo-ai-lab-harmonyos/releases), extract it and install the HAP on your device. Debug-signed HAPs only work on devices included in their signing profile; other devices need an unsigned HAP signed with your own developer account. See [Install from HAP](#install-from-hap).

<details>
<summary>Build from source</summary>

On Windows, use a source path without spaces, such as `D:\DevCode\turbo-ai-lab-harmonyos`. The current build tools may omit `libMNN.so` when the path contains spaces; check `libs/arm64-v8a/` inside the HAP even if the build succeeds.

Install DevEco Studio and the project's HarmonyOS SDK. Open the cloned project, let the IDE synchronize its dependencies, then configure automatic signing with your Huawei developer account and run it on a device.

```sh
git clone https://github.com/Torry2022/turbo-ai-lab-harmonyos.git
cd turbo-ai-lab-harmonyos
```

With the SDK, Node.js, ohpm and signing configured, the command-line equivalent is:

```sh
npm install
ohpm install
node ./node_modules/@ohos/hvigor/bin/hvigor.js assembleHap --no-daemon
hdc install -r entry/build/default/outputs/default/entry-default-signed.hap
```

Model weights are downloaded separately. Rebuilding MNN is optional; see [Inference Backend and Performance](#inference-backend-and-performance).

</details>

### 2. Install models

The app and HAP do not include model weights. Open the app → Model tab → Model Gallery, or select Qwen3-4B-Instruct, MiniCPM5-1B, or Gemma-4-E2B-it and tap load. The app will guide you to download from ModelScope into the app sandbox.

Interrupted downloads resume from verified blocks, with the unfinished block downloaded again. When the model source provides a SHA-256 checksum, the app verifies the completed file before installation. Unverified partial files from older app versions are downloaded again. Installed models remain available.

You can minimize the download window and use the floating button to check progress or pause from another tab. When you reopen the app, unfinished downloads return in a paused state. Tap Continue Download to resume. If the window was minimized when the download finished, the app shows a confirmation and the green checkmark opens the matching model category.

| Model | Size | Capability |
|------|------|------|
| Qwen3-4B-Instruct | ~2.5 GB | Text |
| Gemma-4-E2B-it | ~3.7 GB | Text + Image |
| MiniCPM5-1B (BF16) | ~2.1 GB | Text |

### 3. Start chatting

After the model loads, return to the Chat tab and send a message. Qwen3-4B-Instruct is the default text model. MiniCPM5-1B supports thinking blocks (`<think>`). Gemma-4-E2B-it supports image input.

With a physical keyboard, Enter sends from the chat input and Shift+Enter inserts a line break; the input method handles candidate selection first. Ctrl+N starts a new conversation. Esc leaves the input or closes a dismissible dialog without exiting the app. With the on-screen keyboard, use the send button. Chat content is centered with a maximum width in wide windows; opening the on-screen keyboard reduces the content area while keeping the header and input visible.

### Use the Turbo CLI

Open Turbo AI Lab and enable **命令行控制** (CLI control) on the API Service tab. From the repository, run `python scripts/turbo.py --help`. The CLI can import compatible packages in all four model categories, load installed models, manage the local API, and run chat, decision, embedding, and reranking requests. See the [CLI setup guide](docs/agent-device-guide.md#用-cli-操作-app) for device selection, credentials, and examples.

## Features

Turbo AI Lab is a local AI application for HarmonyOS NEXT that runs a range of MNN models directly on phones, tablets and PCs. Local chat is its primary experience, supported by model management, runtime monitoring and services for other software. Users can work with AI directly on the device or integrate on-device inference into their own applications and workflows. Model inference stays on the device, and the main features work without an internet connection once models are installed.

### Local chat

- Run text and multimodal large language models directly on the device through MNN. Once a model is installed, text conversations, image questions and follow-up questions work without an internet connection. Compatible vision models can take multiple images in a single turn.
- Replies stream as they are generated and can render Markdown, code, formulas, tables and reasoning content. Deep-thinking controls and offline Mandarin dictation are also available.
- **Mathematical notation.** Bundled MathJax typesets inline and display formulas offline, including common AMS notation, in both chat and share images. Copied replies preserve the LaTeX source; unsupported syntax remains visible as source.
- Stop generation, edit a question or regenerate an answer. Content already produced is retained after a stop, timeout or output limit, while regenerated answers remain available as switchable versions that can continue the conversation.

### Context and history

- Conversations, images and answer versions stay on the device. Search titles, message text and previous answer versions, rename or delete conversations, or branch a new conversation from any answer.
- The app measures the actual templated input in tokens, retains the latest complete exchanges that fit and reserves room for the answer. Matching text history can reuse the KV cache, and the exact context used for the latest answer, including omission reasons, can be inspected.
- Message images can be previewed before sending and viewed full screen with zoom and pan. Images remain attached to their original messages so follow-up questions still work after reopening a conversation.
- Turn one or more exchanges into a Light or Dark share image, save it to Photos or open the system share sheet. Conversations can also be exported as Markdown or an image-inclusive ZIP, while complete history supports backup and restore.

### Model management

- The Model Gallery combines MNN's official catalog with supplemental sources for browsing and downloading chat, decision, embedding and reranking models. Chat models can also be filtered by capability. Downloads can be paused, resumed and monitored across tabs, and unfinished tasks can be restored after reopening the app.
- Under Model Management in each category, import a compatible folder or ZIP, or scan directories transferred to the device. Each of the four model categories has independent installation, loading and release controls, and models can be reordered.
- Configure inference threads, generation settings, deep thinking and startup loading. The Models page shows the currently loaded models, effective runtime configuration, memory use and loading history on the device.

### On-device model capabilities

- Chat models handle text and image conversations. Decision models support selection, scoring and yes-or-no judgments through a dedicated trial interface.
- Embedding models convert individual or batched text into vectors, while reranking models reorder candidate text by relevance to a query for retrieval, knowledge-base and other local application workflows.

### API services

- Expose OpenAI-compatible Chat Completions and Responses endpoints together with decision, embedding, reranking, model-listing and runtime-status APIs. Chat endpoints support streaming output, image input, measured token usage and reasoning content.
- Built-in documentation, request examples, API logs and optional authentication make the service usable over a LAN or through HDC forwarding to an offline device.
- Turbo CLI can load and release models, start and stop services, run inference and inspect status from a computer. It can also control multiple devices connected through USB or network debugging at the same time.

### Runtime observability

- The Monitor page brings together model status, CPU, application and system memory, device temperature and storage use. The Chat page also keeps the active model and key runtime state visible.
- View time to first token, prefill and decode time, generation rate, token counts, threads, and generation settings for each answer version. Copy the run record as plain text or export it as JSON.
- Loaded chat models can be tried directly from the Models page. Results are retained by time, can be filtered by model and can be compared in pairs on the same device.

### Multi-device deployment

- The same application adapts to phones, tablets and PCs, switching navigation, history sidebars, content columns and dialog layouts with the window width. Light, Dark and System appearance modes are available throughout.
- The interface supports touch, mouse and physical keyboards. Wide layouts provide sidebars and shortcuts, keyboard commands cover common send and new-conversation actions, and message content can be copied as visible text, Markdown or code according to the task.

## Screenshots

Pura 70 Pro+ screenshots from the v2.6.0 build in Light mode.

<table width="100%">
  <tr>
    <th width="25%">Chat</th>
    <th width="25%">Models</th>
    <th width="25%">API Service</th>
    <th width="25%">Monitor</th>
  </tr>
  <tr>
    <td width="25%"><img src="docs/images/chat.png" alt="Chat" width="100%"></td>
    <td width="25%"><img src="docs/images/models.png" alt="Models" width="100%"></td>
    <td width="25%"><img src="docs/images/service.png" alt="API Service" width="100%"></td>
    <td width="25%"><img src="docs/images/monitor.png" alt="Monitor" width="100%"></td>
  </tr>
</table>

Full-screen captures of the maximized MateBook Pro S window from the v2.6.0 build.

![PC conversation and history](docs/images/pc-chat.png)

<details>
<summary>PC model settings and the phone Model Gallery</summary>

![PC model settings](docs/images/pc-models.png)

<img src="docs/images/model-gallery.png" alt="Phone Model Gallery" width="360">

</details>

<details>
<summary>Tablet landscape conversation and model settings</summary>

Light mode on a MatePad Edge, captured with the v2.6.0 build.

![Tablet conversation](docs/images/tablet-chat.png)

![Tablet model settings](docs/images/tablet-models.png)

</details>


## OpenAI-Compatible API Server

On the Service page, set the port and optionally enable the app-generated API key, then start the server. The page shows a LAN address such as `http://192.168.1.126:8080`. Chat, decision, embedding and reranking endpoints share this address without switching service modes. Load the corresponding model before using an inference endpoint. Switching or releasing a model leaves the server running; requests report when their model is unavailable.

When adding an OpenAI-compatible provider in Cherry Studio, enter the displayed base URL without appending an endpoint. If API-key authentication is enabled, enter the same key, then fetch the model list. The server provides:

- `GET /v1/models`
- `POST /v1/chat/completions`
- `POST /v1/responses`
- `POST /v1/decisions`
- `POST /v1/rerank`
- `POST /v1/embeddings`
- `GET /turbo/runtime`

Inference requests are handled one at a time. While busy, the server returns HTTP 409 without queuing the request; model-list and runtime queries remain available.

The service header provides an endpoint reference. Click a log entry to view and copy its full text. The service list shows the models currently loaded in memory and marks unloaded categories as “未加载” (Not loaded).

The phone bottom bar and narrow sidebar label this entry “API 服务” (API Service). The wide sidebar uses “服务” (Service) with the “本地 API” (Local API) subtitle.

The Service tab shows operational logs for server lifecycle, request paths, model parameters, response status, latency, and output size. It does not log API keys, prompts, or response text.

Wide windows place service settings beside the API logs. Narrowing the window restores a single column without restarting an active server.

<details>
<summary>Image input, protocol limits and background operation</summary>

The server keeps at most 16 connections. Each request must be received within 15 seconds of connecting and must fit within 1 MiB. A send that stalls for 30 seconds, or more than 4 MiB of pending output, closes the connection and requests cancellation of its chat or reranking task. The receive deadline does not limit normal model inference time.

On PCs and 2-in-1 devices, an active API service or model task requests a system background computation task and releases it when finished. The system displays a corresponding notification. In the background, the app also attempts to reduce power-saving restrictions on computation, restoring the default policy when the task ends or the app returns to the foreground. System scheduling can still make background inference substantially slower than foreground inference. Background computation on regular phones and tablets requires additional system authorization, so inference and API use currently require keeping the app in the foreground. Model downloads use an independent background data-transfer task, released when paused or finished. Switching away saves a conversation checkpoint and returning preserves the current state.

Compatible vision models accept multiple images in one turn and preserve their selection order. Reopen the conversation to ask about a specific image. The app counts tokens using the model’s chat template, reserves room for the reply, and keeps recent complete exchanges within the model and device budgets. When accumulated images reach the per-request limit, earlier image exchanges are left out of the current context and stay in the conversation history.

The chat API accepts text and image input, serves the currently loaded chat model, and processes one generation request at a time. For models that emit `<think>`, `/v1/chat/completions` returns reasoning in `reasoning_content`, while `/v1/responses` returns a separate reasoning output item; the final answer remains in the regular text field. Non-streaming Chat Completions reports runtime-measured input and output token counts in `usage`. Streaming requests can set `stream_options.include_usage: true` to receive a final usage chunk. When counts are unavailable or output tokens are estimated, non-streaming Chat Completions omits `usage` and the streaming usage chunk reports null. Responses returns `usage: null` when its count breakdown is incomplete, including responses with reasoning output. The server runs with the app and stops when the app exits. Clients can connect through the device's loopback address, its LAN address, or HDC port forwarding.

With an image-capable model loaded, `/v1/chat/completions` accepts `text` and `image_url` parts in a user message's `content` array. `/v1/responses` uses `input_text` and `input_image`. Supply a PNG, JPEG or WebP Base64 Data URL, or a directly accessible public HTTP/HTTPS URL. With a compatible vision model, a user message can contain multiple image parts, processed in order. Clients must preserve the original image order and include the message history for follow-up questions. Remote images are limited to 10 MiB, a 30-second download and three redirects. Source images must not exceed 40 million pixels. Resized images can total up to 5.12 million pixels per request. The API request body is limited to 1 MiB, so use a URL for larger images. Input token counts include both images and text. If a model declares its context capacity and an image API request exceeds it, the API returns an error. Clients can shorten the input or reduce the reserved output.

Example user message

```json
{
  "role": "user",
  "content": [
    { "type": "text", "text": "Summarize this image." },
    { "type": "image_url", "image_url": { "url": "https://example.com/image.png" } }
  ]
}
```

At the output limit, Chat Completions returns `finish_reason: length`, while Responses returns `status: incomplete` with the `max_output_tokens` reason. Cancellation, timeout, and generation failure return explicit errors. Failed Responses streams end with `response.failed`.

| Capability | Support |
| --- | --- |
| Text messages, streaming, output limits, temperature, Top-P | Supported |
| Separate reasoning and answer output | Supported |
| Tool calls, JSON mode, JSON Schema | Rejected with an explicit unsupported-feature error |
| Responses history IDs, server-side conversations, background tasks and storage | Rejected with an explicit unsupported-feature error |
| Custom stop sequences, seeds and multiple completions per request | Not currently supported |

</details>

### Use the API over USB when the device is offline

Connect the device to your computer with a data cable and enable USB debugging. Load a chat model in Turbo, then start the service on the API page. The Command-line control toggle is for the Turbo CLI.

The API client on the computer connects to `http://127.0.0.1:18080/v1`. In the `fport` command, the first port (`18080`) is on the computer. You can choose another available port and update the client URL to match. The second port (`8080`) is on the HarmonyOS device and must match the port shown on Turbo's API page. HDC forwards the request over USB, so the device can respond without Wi-Fi or a LAN connection.

Run this example in PowerShell 7.2 or later. Replace `DEVICE_ID` with the USB device ID shown by `hdc list targets -v`. At the `TURBO_API_KEY` prompt, enter the API key from Turbo's API page. Press Enter if API authentication is off.

```powershell
hdc list targets -v
$device = 'DEVICE_ID'
$forward = hdc -t $device fport tcp:18080 tcp:8080
if ($LASTEXITCODE -ne 0 -or "$forward" -notmatch 'result\s*:\s*OK') {
    throw "HDC could not forward the port: $forward"
}

$base = 'http://127.0.0.1:18080/v1'
$apiKey = Read-Host 'TURBO_API_KEY' -MaskInput
$headers = @{}
if ($apiKey) { $headers.Authorization = "Bearer $apiKey" }

$models = Invoke-RestMethod -Uri "$base/models" -Headers $headers -NoProxy
$models.data | Select-Object id
```

Replace `CHAT_MODEL_ID` with the ID of a loaded chat model from the response, then run this in the same terminal. If the list is empty, load a chat model in the app first.

```powershell
$body = @{
    model = 'CHAT_MODEL_ID'
    messages = @(@{ role = 'user'; content = 'Reply with one number only: What is 8 plus 4?' })
    max_tokens = 128
    stream = $false
} | ConvertTo-Json -Depth 5 -Compress

$reply = Invoke-RestMethod -Method Post -Uri "$base/chat/completions" `
    -Headers $headers -ContentType 'application/json; charset=utf-8' `
    -Body $body -NoProxy -TimeoutSec 90
$reply.choices[0].message.content
```

In the offline MatePad Edge test, the model returned `12` to this arithmetic question in Chinese. Remove the forward when you finish.

```powershell
hdc -t $device fport rm tcp:18080 tcp:8080
```

Other OpenAI-compatible clients can also use `http://127.0.0.1:18080/v1`. For image input on an offline device, use a Base64 data URI. See the [device operations guide](docs/agent-device-guide.md) for offline model transfer and installation.

### Runtime status

`GET /turbo/runtime` exposes CPU, memory, temperature, threads, storage and chat-model state using the same server authentication. It remains available during generation without opening the Monitor page. It also exposes the latest API chat generation configuration and timings without conversation content. Numeric fields have explicit units and sample timestamps; see the [runtime API reference](docs/runtime-api_EN.md). Both the Monitor page and chat memory indicator use RSS (resident memory).

### Embeddings API

Select “向量” (Embeddings) on the Models page, download a model from the Model Gallery and load it before calling `POST /v1/embeddings`. Sources include the official MNN catalog and the supplemental BGE-small-zh-v1.5 package.

`input` accepts one string or an array of up to 64 strings, with at most 512 tokens per string. The response contains floating-point vectors in input order and actual input token counts in `usage.prompt_tokens`. Vector dimensions depend on the model. The supported encoding format is `float`.

```json
{ "input": ["Local semantic search", "Convert text to vectors"], "encoding_format": "float" }
```

### Decision API

Select and load a model in the Decision Model category, then call `/v1/decisions`. One decision model can be loaded at a time. Release it before switching to another. Chat, decision, embedding and reranking models are managed separately while the API server remains running.

Download Laya and H2O-Lightning from the Decision Models category in the Model Gallery, then select and load them on the Model page. Choose between H2O-Lightning INT4 and INT8 to see each package's download size and installation status.

H2O-Lightning supports model packages retaining only the 255 candidate-label outputs to reduce loading memory. The package's output format must match the decision wrapper. See the [H2O decision wrapper](scripts/h2o/README_EN.md) for conversion instructions.

`POST /v1/decisions` supports `choice`, `score`, and `boolean` tasks. Omit `model` to use the loaded decision model, or supply its ID from `GET /v1/models`. H2O-Lightning also accepts an optional `image` field containing a PNG, JPEG, or WebP Base64 data URI. Its trial dialog provides an image picker. The complete request body is limited to 1 MiB. Returned candidate probabilities preserve each model's calculation rules and numeric precision. H2O responses include the actual input token count in `metadata.input_tokens`, including the prompt template and options. `metadata.cpu_threads` reports the verified runtime CPU thread count. Decision-model threads can be adjusted under Runtime Configuration on the Model page. Changes take effect when the model is reloaded. Scores are probability-weighted expected levels. The Service page's API Guide includes request examples.

## Install from HAP

See the [device operations guide](docs/agent-device-guide.md) for automated setup and device operation.

[Releases](https://github.com/Torry2022/turbo-ai-lab-harmonyos/releases) provide signed HAPs (only for devices included in the current profile). Install via hdc:

Each Release also provides a ZIP containing the HAP, `LICENSE`, and `NOTICE`. Extract the ZIP before installing its HAP. Packages do not include model weights.

```sh
hdc install -r turbo-ai-lab-harmonyos-vX.Y.Z-signed.hap
```

You can also sideload the HAP with [Xiaobai Debug Assistant](https://github.com/likuai2010/auto-installer). Debug-signed packages only work on devices included in the current profile; for other devices, download the unsigned HAP and re-sign it with your own developer account.

## Model Management

Select Chat, Decision, Embedding or Reranking on the Models page to install, import and load compatible models in that category. The four categories are managed separately and share one API server.

- **Model Gallery**: browse and download models by category. ModelScope is the default; some models also offer Hugging Face or Modelers. Switching sources starts a new download from the selected repository. The bundled catalog can be browsed offline; online refreshes update the catalog and summaries. Capability tags support filtering and do not mean every model has been tested on a device.
- **Folder import**: select a complete MNN model directory through the system picker. The app checks available storage, then copies and validates the files without changing the source directory. If the picker cannot open, retry or use ZIP import.
- **ZIP import**: select a ZIP containing a complete MNN model directory. The app checks space for the staging copy; extraction needs additional space. Error messages identify the failed stage: copying, extraction, validation, or saving. The app does not impose a 2 GB limit, but large imports still depend on system support and available storage.
- **Manual directory transfer**: useful for large models, offline imports, or when ZIP import fails. Push the directory, then scan it under Model Management.

Before downloading, the app checks the configuration and required files for the model type and pins the repository revision. Packages with confirmed configuration problems show the specific reason. Conversation and embedding catalogs use the official MNN catalog with supplemental models; decision and reranking compatibility is listed below.

Select a category on the Models page to import a folder or ZIP, or scan a directory copied to the device. From a computer, use `turbo model import LOCAL_DIRECTORY --type TYPE` to transfer and register the package. The following package formats are supported.

| Model type | Supported local packages |
| --- | --- |
| Chat `chat` | A complete MNN chat package with its chat configuration, tokenizer and weights. Multimodal packages also require the matching vision files. |
| Decision `decision` | A Laya FP16 package matching the gallery format, or a complete MNN package using the H2O-Lightning v1.4.2 decision format. |
| Embedding `embedding` | Recognized MNN text encoder packages, such as the BGE and GTE packages in the gallery. A standalone encoder graph with an external tokenizer cannot be imported directly. |
| Reranking `rerank` | Only the supported official MNN Qwen3-Reranker 0.6B, 4B and 8B packages. Import checks the model graph fingerprint and weight file size. Once loaded, use [`/v1/rerank`](docs/rerank-api_EN.md). |

See the [device operations guide](docs/agent-device-guide.md#准备与导入模型) for transfer directories and commands.

### Manually Push Chat Models

Replace `DEVICE_ID` in these commands with the target device ID shown by `hdc list targets`.

The model directory must be in **MNN format** — exported via MNN `llmexport.py` from HuggingFace weights, containing `config.json`, `llm_config.json`, tokenizer file, `llm.mnn`, `llm.mnn.weight`, etc. Original HuggingFace safetensors, GGUF, and MLX weights cannot be used directly.

#### Pushing built-in model directories

Use the following commands to restore built-in model directories when in-app download is unavailable:

```sh
cd models
hdc -t DEVICE_ID file send -b com.torry.turbochat gemma-4-E2B-it-MNN /data/storage/el2/base/haps/entry/files/
hdc -t DEVICE_ID file send -b com.torry.turbochat MiniCPM5-1B-MNN /data/storage/el2/base/haps/entry/files/
hdc -t DEVICE_ID file send -b com.torry.turbochat Qwen3-4B-Instruct-2507-MNN /data/storage/el2/base/haps/entry/files/
```

> The `-b` flag specifies the bundle name and is required to write into the app sandbox.

#### Registering a pushed model as an import

Before the first manual transfer, open Models → Chat → Model Management and select Scan Pushed Directories once to create `model-imports/`. Scan again after the complete directory has been transferred.

To register a pushed model as an imported model:

1. Prepare a complete MNN model directory. It should contain `config.json`, `llm_config.json`, `llm.mnn`, `llm.mnn.weight`, tokenizer files, and related metadata.
2. The example below uses `models/Qwen3-4B-Instruct-2507-MNN`. The model can also be stored elsewhere; run the push command from its parent directory.
3. Run `hdc file send` from the parent directory of the model directory:

   ```sh
   cd models
   hdc -t DEVICE_ID file send -b com.torry.turbochat Qwen3-4B-Instruct-2507-MNN /data/storage/el2/base/haps/entry/files/model-imports/
   ```

4. Verify the directory on the device:

   ```sh
   hdc -t DEVICE_ID shell -b com.torry.turbochat ls -la /data/storage/el2/base/haps/entry/files/model-imports/Qwen3-4B-Instruct-2507-MNN
   ```

   The directory should contain `config.json`, `llm_config.json`, `llm.mnn`, `llm.mnn.weight`, and tokenizer files.

5. On the Models page, select the chat category and scroll to Model Management.
6. Tap "Scan pushed directory". The app checks the configuration, weights, and chat template, then adds compatible models to the list.
7. Select the new imported model from the model list and load it.

For folder import, zip import, and directory scanning, the app reads `is_visual` from `llm_config.json` to detect image capability automatically. The app generates a short display name, preserving key identifiers such as the model generation, parameter size, variants like `VL`, and quantization markers where possible. Existing names are preserved; clear the short-name field in the imported model settings and save to regenerate it.

The scanner only checks first-level subdirectories under `model-imports/`. Directory names must not contain `/`, `\`, or `..`. On Windows, run `hdc file send` from the parent directory of the model directory to avoid preserving extra parent paths or writing backslashes into the app sandbox. If your model is not under the repository `models/` directory, `cd` to that model directory's parent before pushing.

The app checks chat templates when downloading from Model Gallery, installing preset models, and scanning imports. It uses the model configuration's `jinja.chat_template` when available. For older packages with complete standard ChatML role templates or a recognized ChatML prompt template, it adds the corresponding Jinja template automatically. Unrecognized formats are reported as incompatible; add the model's own Jinja template before importing again.

## PC-side Model Download Scripts

```sh
# Qwen3-4B-Instruct (~2.5 GB)
./scripts/download_qwen3_4b_mnn.sh

# Gemma-4-E2B-it (~3.7 GB)
./scripts/download_gemma4_e2b_mnn.sh

# MiniCPM5-1B BF16 (~2.1 GB)
./scripts/download_minicpm5_1b_mnn.sh
```

Specify an output directory:

```sh
./scripts/download_minicpm5_1b_mnn.sh /path/to/MiniCPM5-1B-MNN
```

Requires the Python modelscope package: `pip install modelscope`.

## Model Format

The app uses **MNN model directory** format. Built-in models are downloaded from ModelScope: Qwen3-4B-Instruct and Gemma-4-E2B-it from the [MNN organization](https://modelscope.cn/organization/MNN), MiniCPM5-1B BF16 from [TorryJi](https://modelscope.cn/models/TorryJi/MiniCPM5-1B-MNN-BF16). Original HuggingFace weights must be converted via MNN `llmexport.py` before use.

## Inference Backend and Performance

On the Models page, select Inference Benchmark from the Currently Loaded card to test the current chat model with a fixed prompt. Open Benchmark Records at the top of the model list. Records appear newest first and can be filtered by model. Open a single run or choose Compare to select two runs. Changing the filter keeps your selections. The summary shows TTFT, decode speed (tok/s), and peak sampled app RSS (MiB). Details include per-run request latency, prefill and decode times, actual CPU threads, and token counts.

If a model fails to load, you can retry or copy diagnostics from the dialog. If the app exits during loading, reopen it and select the affected model on the Models page to see the interrupted attempt.

The current version runs local inference with the **MNN CPU backend**. GPU / NPU backends are not integrated yet. All four model categories offer CPU inference thread controls under Runtime Configuration. The range starts at 1 and ends at the device’s online logical CPU count, capped at 16. Chat and reranking default to 6. Decision and embedding models default to 4. Settings can be edited while a model is loaded. Select Reload to release and reload the loaded model with the new settings. Generation parameters and thinking settings take effect on the next generation without reloading.

To build MNN yourself, use the pinned commit above with the repository's [PowerShell](scripts/build_mnn_ohos.ps1) or [Shell](scripts/build_mnn_ohos.sh) build script. Specify the source directory with the `-MnnRoot` parameter or the `MNN_ROOT` environment variable, respectively. Build version and patch details are recorded in `BUILD_INFO.json`.

On-device LLM decoding includes token-by-token serial stages, and actual throughput can also be limited by memory bandwidth, cache contention, and system thermal control. TTFT uses a monotonic clock and stops when the app receives the first model text, including reasoning. Chat timing starts before input preparation. The model benchmark starts timing at each generation call and shows TTFT, MNN decode speed (tok/s), and sampled app RSS peak (MiB). Its details include per-run request latency, prefill and decode times, and actual CPU threads. Chat output speed uses the interval from the first meaningful text to request completion. Exports include the app-observed TPOT estimate in ms/token. Re-tokenized output counts and their derived rates are marked as approximate. App CPU, resident memory, and battery temperature provide context for these numbers. The [inference timing guide](docs/inference-performance.md) describes the measurement boundaries and the API timing script.

## Architecture

```text
ChatViewModel / OpenAiApiServer
    |-- GenerationWorkflow / NativeInferenceService
    |-- DecisionService
    |-- EmbeddingService
    `-- RerankerService
                |
       N-API Bridge (libentry.so)
    |-- MnnLlmRunner       text / image
    |-- Laya / H2O         decisions
    |-- MNN Embedding      text vectors
    `-- MNN Reranker       scoring
                |
       MNN Runtime / CPU Backend
```

The conversation, decision, embedding and reranking paths share the MNN CPU runtime. A shared execution permit coordinates model tasks; the models can remain loaded independently. Installation, import, preflight checks and loading records are managed in ArkTS. The local API uses these same runtime paths. See [Core Inference Pipeline Evolution](docs/architecture/core-inference-evolution.md).

## Native API

ArkTS accesses the Native bridge through `libentry.so`. The maintained signatures and result types are in the [type declarations](entry/src/main/cpp/types/libentry/Index.d.ts).

- Conversation generation prepares the actual input, then runs text, raw-prompt or image inference, returning text, stop reasons, token counts and Native timings.
- Laya and H2O provide explicit loading, decision and release operations. Reranking provides loading, scoring, cancellation and release through its service wrapper.
- The embedding service uses `embeddingAsync` to load models, encode text and release models, returning vectors and actual input token counts.
- The bridge also exposes thread information, generation cancellation and diagnostic controls. ArkTS services coordinate execution ownership and model lifecycle.

## Testing and Debugging

[Host regression CI](.github/workflows/host-regression.yml) runs on pushes to `main` and pull requests targeting `main`. It covers chat history, automatic titles, message copying, model imports, API state and model catalog tooling. It can also be started manually from the Actions page.

See the [test and acceptance checklist](docs/testing.md) for device scenarios and result recording (Chinese).

These tests run on a host computer with mocked system interfaces and require neither model weights nor a device. ArkTS compilation, HAP builds, signing and device validation still use DevEco Studio.

Content diagnostics can be enabled temporarily in Settings to inspect the latest text request, answer and generation parameters in `raw_output_debug.txt` through hdc. Recording is off by default and is cleared when disabled, on restart or when a conversation is deleted. Image, decision and reranking requests do not record their content.

Replace `DEVICE_ID` in these commands with the target device ID shown by `hdc list targets`.

```sh
hdc -t DEVICE_ID shell -b com.torry.turbochat cat /data/storage/el2/base/haps/entry/files/raw_output_debug.txt
```

## License

This repository's source code is licensed under Apache-2.0.

MNN Runtime and model weights follow their respective upstream licenses or model-card terms. This repository and Release HAPs do not include model weights. Users who download models through the Model Gallery, scripts, or manual push should follow the terms of the corresponding upstream source.

- [H2O-Lightning-4B-MNN-INT8](https://modelscope.cn/models/TorryJi/H2O-Lightning-4B-MNN-INT8)
- [Laya-Multilingual-MNN-FP16](https://modelscope.cn/models/TorryJi/Laya-Multilingual-MNN-FP16)
- [MNN](https://github.com/alibaba/MNN)
- [Qwen3-4B-Instruct-2507-MNN](https://modelscope.cn/models/MNN/Qwen3-4B-Instruct-2507-MNN)
- [Gemma-4-E2B-it-MNN](https://modelscope.cn/models/MNN/Gemma-4-E2B-it-MNN)
- [MiniCPM5-1B-MNN-BF16](https://modelscope.cn/models/TorryJi/MiniCPM5-1B-MNN-BF16)
- [MNN-Pocket-0.3B-MNN (INT4)](https://modelscope.cn/models/MNN/MNN-Pocket-0.3B-MNN)

## Project Origin and Evolution

This project started from [Turbo1123/turbo-ai-chat-harmonyos](https://github.com/Turbo1123/turbo-ai-chat-harmonyos). The upstream repository's first two commits established an on-device ArkTS → N-API → C++ → MNN inference pipeline with Gemma 4 text generation, streaming output, and multi-turn conversation, providing a working foundation for subsequent development.

While retaining that foundation, this repository gradually expanded the Gemma 4-oriented implementation into a general inference path for compatible MNN model directories. It completed the image-input path from ArkTS to MNN and added generation control, stop reasons, token statistics, model-directory validation, and lifecycle management. At the application layer, subsequent work added model switching and import, the online Model Gallery, offline voice input, runtime monitoring, and an OpenAI-compatible LAN API.

The repository has since left the original fork network and is now maintained independently, while preserving the upstream commit history, Apache-2.0 license, and source attribution. See [Core Inference Pipeline Evolution](docs/architecture/core-inference-evolution.md) for the upstream baseline, implementation changes, and corresponding commits, and [`MODIFICATIONS.md`](MODIFICATIONS.md) for file-level modification notices. The complete code difference is available at [`f946a84...main`](https://github.com/Torry2022/turbo-ai-lab-harmonyos/compare/f946a842...main).

## Acknowledgments

Thanks to [Turbo1123](https://github.com/Turbo1123) for open-sourcing the original [Turbo AI Chat](https://github.com/Turbo1123/turbo-ai-chat-harmonyos) project, which provided the starting point for this application's continued development.

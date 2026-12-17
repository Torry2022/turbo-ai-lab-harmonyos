# Turbo AI Lab

> [!IMPORTANT]
> **本项目正式更名为 Turbo AI Lab！**
>
> v2.6.0 同时带来全新的 Buddy 图标和启动画面。

[English](README_EN.md) | 中文

![License](https://img.shields.io/badge/license-Apache--2.0-blue)
![HarmonyOS](https://img.shields.io/badge/HarmonyOS-NEXT-orange)
![Runtime](https://img.shields.io/badge/runtime-MNN%20CPU-green)

![Turbo AI Lab 深浅色界面海报](docs/images/hero.png)

**Turbo AI Lab 是面向 HarmonyOS NEXT 的本地 AI 应用**，可在鸿蒙手机、平板和 PC 上运行和管理兼容的 MNN 模型，支持对话、决策、文本向量和重排任务。你既可以在应用中进行文字对话与图片问答，也可以通过 API 和 Turbo CLI 使用设备上的模型，将本地推理接入自己的应用与工作流。模型推理在设备端完成，安装模型后可离线使用。

> 当前版本基于 MNN 开发快照 [`f0b6105c`](https://github.com/alibaba/MNN/commit/f0b6105c5c7f901b1531dd4c23afa8a00b454db3) 构建。自行编译运行库时，请使用下文提供的构建脚本。

项目包含[MNN 兼容性补丁](third_party/mnn/patches/README.md)，用于文本与流式输出兼容、模型加载校验、运行时线程读取和生成参数更新。构建脚本会自动应用这些补丁。

## 目录

- [项目背景](#项目背景)
- [近期重要改进](#近期重要改进)
- [系统要求](#系统要求)
- [快速开始](#快速开始)
- [功能](#功能)
- [截图](#截图)
- [OpenAI 兼容 API 服务](#openai-兼容-api-服务)
- [从 HAP 直接安装](#从-hap-直接安装)
- [模型管理](#模型管理-1)
- [PC 侧下载模型脚本](#pc-侧下载模型脚本)
- [模型格式说明](#模型格式说明)
- [推理后端与性能](#推理后端与性能)
- [架构](#架构)
- [原生接口](#原生接口)
- [测试与调试](#测试与调试)
- [许可证](#许可证)
- [项目来源与演进](#项目来源与演进)
- [致谢](#致谢)

## 项目背景

Turbo AI Lab 采用原生推理链路（ArkTS → N-API → MNN → CPU），在鸿蒙设备本地完成模型推理：

- **架构原生**：推理层直接对接 HarmonyOS NDK，无 Android 兼容层转译开销
- **模型安装便捷**：可从模型广场的可用下载源安装，也支持导入本地模型包
- **工程可复用**：MNN Runtime 封装、流式输出管线、Markdown 渲染等模块可作为其他鸿蒙 AI 应用的集成参考

项目可作为鸿蒙本地 AI 应用的开发与集成参考。

## 近期重要改进

### v2.6.4 — 改进流式回答、行内公式与对话标题

- **流式回答**。生成回答时，向上翻阅前文，新内容不会把页面拉回底部。若生成在思考阶段中断，已生成的思考内容仍可查看，后续追问会跳过这一轮。
- **行内公式**。聊天和分享图都能排版美元符号内侧带空格的公式，例如 `$ x^2 $`。同一段中的美元价格按原文显示。
- **对话标题**。自动命名只依据你的第一个问题，减少回答内容对标题的干扰。如果模型只给出计算结果，标题仍显示原问题的预览文本。

### v2.6.3 — 保留对话草稿，改进模型加载与监控

- **对话草稿**。应用运行期间，每段对话各自保留待发的文字和图片，切换模型也不会丢失。发送后可以立即写下一问。编辑重发时，即使输入超限或在准备阶段取消，修改的内容也会保留。
- **模型加载**。切换模型后，先前的安装检查不会再触发加载或下载提示。调整模型顺序或刷新目录时保留自定义配置路径。
- **运行状态**。监控页分别显示各模型的运行状态。通过 `/turbo/runtime` 或 Turbo CLI 可核对加载时请求的线程数和实际 CPU 并行上限。

### v2.6.2 — 改进推理测速和决策试用

- **推理测速**。模型页展示 MNN 解码速度，聊天显示 App 输出速度。运行详情可查看首字时延（TTFT）和各阶段耗时。
- **决策试用**。可在试用窗口直接加载已选模型，加载后接着使用已填好的内容。
- **浏览模型**。在模型列表上左右滑动即可切换分类。

### v2.6.1 — 离线数学公式排版，分享图完整呈现

- **离线公式排版**。内置 MathJax，支持行内公式、独立公式和常见 AMS 数学语法。
- **聊天和分享图**。列表、表格和思考内容中的公式都可排版，分享长图时也能保留宽公式的完整内容。
- **保留公式原文**。复制回答时保留 LaTeX 原文。

### v2.6.0 — 正式更名为 Turbo AI Lab

- **应用更名**。新名称为 Turbo AI Lab，同步更新应用图标和启动画面。沿用原包名和签名身份覆盖安装，可继续使用已有对话、模型和设置。
- **选择下载源**。同一个模型包有多个可用来源时，可以在下载弹窗中选择。
- **折叠屏适配**。修正折叠屏展开后页面与系统栏重叠的问题。

### v2.5.1 — 更新模型目录，修复聊天气泡布局

- **模型目录更新**。内置更新后的 MNN 模型目录，首次离线打开也能浏览。
- **聊天气泡排版**。窄屏上可完整显示回答状态，点按被省略的模型名可查看全名。

### v2.5.0 — 四类模型支持离线导入

- **离线导入模型**。在模型页选择分类后，可从设备上的文件夹或 ZIP 导入兼容模型包。也可在电脑上用 Turbo CLI 将完整目录传到断网设备并注册。
- **模型兼容范围**。决策模型支持 Laya FP16 和符合 H2O-Lightning v1.4.2 决策格式的 MNN 包，向量模型支持可识别的 MNN 文本编码器包，重排支持已识别的 MNN 官方 Qwen3-Reranker 包。

### v2.4.0 — 多轮上下文与多图问答

- **长对话按 Token 保留上下文**。应用为回答预留空间，优先带入最近的完整问答。模型页显示当前采用的上下文窗口，也可以在对话中查看本轮实际使用的内容。
- **一轮可发多张图片**。兼容的视觉模型按选择顺序接收图片，保存后仍可追问指定图片。Chat Completions 和 Responses 接口也支持多图输入。
- **运行记录可直接复制**。在回答的运行详情中复制纯文本，也可导出 JSON 文件。

### v2.3.0 — 对话图片分享、试跑记录和 Turbo CLI

- **从一台电脑并行操作多台设备**。通过 HDC 使用 Turbo CLI，导入对话模型、加载模型、管理 API 和发起推理。支持 USB 和网络调试，设备断网时仍可用 USB。
- **把对话分享为图片**。选择一轮或多轮问答，预览深浅色长图，再保存或分享。宽表在聊天中可横滑，在分享图中可按列分段。Python 代码在聊天和分享图中都能高亮。
- **保留并对照模型试跑记录**。按模型筛选历史记录，选两次结果对照。
- **遇到模型加载问题时可重试**。可以复制诊断信息，或重开 App 查看上次加载中断。

### v2.2.0 — 管理模型下载，试跑对话模型

- **下载任务**。收起下载窗口后，切换页面仍可查看进度。重开 App 后，可以从悬浮按钮继续未完成的下载。
- **对话模型试跑**。在模型页用固定提示词试跑当前已加载的对话模型，查看首段等待、生成速度和应用内存峰值。
- **模型广场**。H2O-Lightning-4B 提供 INT4 和 INT8 下载选项，选择前可查看各版本的大小。

### v2.1.0 — 端侧向量模型接入本地 API

- 新增向量模型支持，可在设备本地将文本转换为向量，用于语义检索、文本相似度比较等场景。
- 在模型广场下载并加载向量模型，即可通过 OpenAI 兼容 API 为其他应用提供文本向量服务，支持批量处理。

### v2.0.0 — 完善对话管理和端侧推理

- **导出与备份恢复**。将对话导出为 Markdown 或包含图片的 ZIP，完整历史备份保留图片、全部回答版本和分支来源。
- **对话分支**。从助手回答创建独立会话，保留截至该回答的历史，并可返回来源对话。
- **上下文管理与查看**。查看每次回答实际携带的消息及省略原因。依据模型声明的上下文上限裁剪较早的完整问答，并为输出预留空间。
- **图片多轮对话与 API**。支持围绕原图连续追问，OpenAI 兼容对话 API 支持图片输入和远程图片 URL。
- **KV 缓存和中断保存**。连续文字对话可复用 KV 缓存，加快后续回答。停止、超时或达到输出上限时保留已生成的内容。
- **运行详情与模型管理**。查看和导出每次回答的运行参数和耗时，也可通过 API 读取运行记录。模型页显示已加载的模型和内存占用，支持逐个释放。
- **下载与资源优化**。下载前确认完整模型版本，改善文件校验、失败提示及中断后的继续下载。完善支持设备上的后台任务管理，降低 H2O-Lightning 的加载内存与存储需求。

<details>
<summary>查看 v1.22.0 及更早版本</summary>

**决策模型与运行配置（v1.22.0）**

- 模型广场新增 H2O-Lightning INT8，支持文本和图片的选择、评分与是非判断，可通过试用窗口和 API 调用。
- 聊天、决策和重排模型统一线程调节与重新加载操作，按设备逻辑 CPU 数提供范围，最多 16 线程，并明确各项设置的生效时机。
- 服务页以完整模型名和状态标签展示已加载模型，长名称单行滚动；精简决策与重排模型的安装入口。
- 修复深度思考开关的模板识别兼容性，减少聊天滚动时的状态更新与解析开销，并修正跨文本块复制的内容顺序。
- 手机底栏选中态统一为蓝色。

**启动画面（v1.21.1）**

- 背景匀速渐亮后平滑过渡到主界面。
- 横向窗口使用独立背景，保留完整光环，光带自然延伸至窗口两侧。

**流式显示与旧模型兼容（v1.21.0）**

- 生成中的文字逐步呈现并短暂淡入，改善 Markdown 更新与代码块排版。
- 协调手机键盘开合与聊天列表位置，手动滚回底部后恢复跟随输出。修复正常结束的回答未进入后续上下文、首条问题发送后草稿残留的问题。
- 自动补全可识别的旧 ChatML 对话模板，过滤非对话用途的模型条目，并在下载权重前提示已确认的模型包配置问题。

**官方模型目录与深度思考开关（v1.20.0）**

- 模型广场接入 MNN 官方对话模型目录和魔搭 Qwen3-Reranker 列表，保留补充目录与离线缓存。按能力标签筛选，宽窗口使用双列卡片。
- 为支持切换的模型提供深度思考开关，按模型保存，从下一次请求生效，也适用于具有相应模板的导入模型。
- 根据官方资料整理模型简介，通过独立在线文件更新并缓存。新条目尚无专属简介时使用默认描述。

**图片预览与多模态对话（v1.19.0）**

- 发送前预览图片，点击消息中的图片可全屏查看，支持双指缩放、双击缩放与拖动。
- 改善图片附件在保存、编辑及复制中断后的保留与清理，修复旧版 Gemma 4 模型包的图片预处理和多模态推理线程配置。
- 优化模型广场卡片、筛选项及目录刷新，修复运行指标刷新时顶部状态文字滚动受干扰的问题。

**聊天历史保存与恢复（v1.18.3）**

- 完整写入后再替换历史记录，写入失败时保留原数据。历史索引损坏或丢失时，从有效备份恢复上次选中的对话。

**模型设置与服务反馈（v1.18.2）**

- 将重排模型管理与运行配置分开，统一参数区域的展开动效与线程变更提示。
- 推理期间仍可查看接口文档，支持打开完整 API 日志，并区分模型未加载、请求繁忙及服务异常等状态。

**线程配置与生成参数修复（v1.18.1）**

- 修复先加载的模型限制后续模型线程数的问题，聊天与重排模型按各自的线程配置运行。
- 调整生成参数后从下一次请求生效；加载模型时保留当前参数，温度为 0 时使用贪心采样。

**重排模型与 API 服务（v1.18.0）**

- 增加重排模型分类，支持独立导入、加载和释放兼容的 Qwen3-Reranker MNN 模型，通过 `/v1/rerank` 对候选文本按相关性排序。
- API 服务统一提供聊天、决策和重排接口，按各自模型状态响应；更换或释放模型时，服务保持运行。
- 统一模型列表样式，精简服务页的信息展示，并在调用说明中提供模型准备要求与请求示例。

**模型兼容与运行监控（v1.17.0）**

- 更新 MNN 运行库，改善新文本和多模态模型的兼容性，并保留流式输出中的模型自定义标记。
- 加载模型时显示流光加载条和实际加载用时；修正添加图片按钮在深浅色模式下的填充。
- 增加可在生成期间查询的运行状态 API；监控页和聊天状态栏统一使用 RSS 表示常驻内存。

**回答版本与历史搜索（v1.16.0）**

- 重新生成时保留旧回答，可在气泡内切换版本；后续提问使用当前选中的回答作为上下文，历史搜索也能定位到旧版回答。
- 回答顶栏以标签显示停止、中断、超时或达到输出上限等状态，并随各版回答保存；宽窗口历史栏采用轻微色差与圆角区分区域。
- 改进自动命名，保留长问题首尾的关键信息，并改善英文标题；生成标题后，聊天页顶部与历史列表同步更新。

**自动命名对话与侧栏优化（v1.15.0）**

- 新对话首轮回答后，空闲时使用已加载模型生成标题；提问或切换模型优先，手动命名不会被覆盖。
- 调整宽窗口历史栏的位置、宽度与留白，统一重命名按钮样式，并对齐平板和 PC 的设置按钮与输入框下沿，收紧消息之间的留白。

**聊天历史与端侧决策（v1.13.0）**

- 本地保存与管理对话，保留回复模型与模型切换记录。
- Laya 支持本地选择、评分和是非判断，并提供 `/v1/decisions` API。
- 长文本输入支持原地展开，API 26 及以上支持跨 Markdown 文本块选取。
- API 26 及以上手机接入官方沉浸光感底栏；新安装默认跟随系统外观。

**导航与模型导入改进（v1.12.0）**

- 手机底部导航与宽窗口侧栏加入图标，宽侧栏保留副标题；手机导航采用随主题切换的毛玻璃背景，并调整底部内容避让。
- 修复重复导入时短名称丢失关键标识的问题；扫描目录不再导致整页按钮闪动，没有新增模型时保留当前选择和参数编辑。

**本地模型导入优化（v1.11.1）**

- 支持在设备上选择文件夹导入模型，保留 ZIP 导入与已推送目录扫描。
- 增加导入空间检查和分阶段错误提示，优化自动短名称并保留已有名称。

**PC 菜单与聊天交互（v1.11.0）**

- PC 标题栏新增对话、设置和帮助菜单，支持悬停切换菜单，并提供快捷键说明与关于窗口。
- 聊天输入框上方常驻当前模型名称和状态灯；未加载模型时点击输入区域，可前往模型页加载。
- 支持选择部分消息文本复制，PC 右键优先复制所选文本；优化发送与麦克风按钮切换及启动画面。
- 模型广场无匹配结果时显示图标提示，并可一键清空筛选；模型默认生成参数的来源说明见[参数说明](model-catalog/generation-defaults.md)。

**运行时与模型兼容性（v1.10.1）**

- 扩展 MNN 模型兼容性，并修复部分模型的注意力掩码和连续文本请求问题。
- 模型广场加入最低 App 版本要求；下载前提示升级，避免安装当前版本无法运行的模型。
- 修复停止生成后无法重试的问题，并改进麦克风权限错误提示。
- 优化宽窗口底部布局：滚动页面延伸至屏幕底边，聊天输入框与侧栏设置按钮对齐，并保留底部间距和键盘避让。
- 手机软键盘弹出时隐藏底部导航，收起后恢复，避免导航栏占用输入区域。

**浅色模式与外观设置（v1.10.0）**

- 新增浅色模式，可在设置中选择深色、浅色或跟随系统，重启后保留选择；继续使用原有 Logo 和启动图。
- 宽窗口的设置入口位于侧栏底部，手机通过左上角 Logo 菜单进入；同步调整页面、弹窗、模型标签和指标状态色，以及顶栏和底部导航的衔接。
- 为 Tab 切换和设置等弹窗的开关加入过渡动画；宽窗口监控页的模型名称与状态分行显示，减少卡片下方空白。

**界面样式（v1.9.1）**

- 保留原有页面布局，统一按钮的主次配色、文字、尺寸和圆角，并调整输入框与参数滑块的样式。
- 优化轻量操作的点击区域，为代码块的复制按钮预留空间，修正模型广场刷新状态文字显示不全的问题。

</details>

## 系统要求

| 项目 | 建议配置 |
|------|----------|
| 系统 | HarmonyOS NEXT，项目当前 `compatibleSdkVersion` 为 `6.1.0(23)`，`targetSdkVersion` 为 `6.1.1(24)` |
| 设备 | ARM64 鸿蒙手机、平板或 PC（`phone` / `tablet` / `2in1`）。模拟器不作为本项目的本地 MNN 推理目标 |
| 运存 | 建议 8 GB 及以上运行 Qwen3-4B-Instruct / Gemma-4-E2B-it；较低内存设备可优先选择 MiniCPM5-1B 等轻量模型 |
| 存储 | HAP 体积较小，模型权重占用为主要部分；单个 MNN 模型目录通常需要数 GB 存储空间 |
| 网络 | 在线下载需能访问所选模型源（魔搭、Hugging Face 或魔乐，取决于模型）；也可离线导入，已安装模型可离线运行 |

## 快速开始

**让 AI 助手操作设备？** 给它 `Torry2022/turbo-ai-lab-harmonyos` 或仓库链接，并指向[设备操作指南](docs/agent-device-guide.md)。指南涵盖 HAP 下载与签名、离线导入模型、USB 调用 API 和 Turbo CLI。

> 从 v2.0.0 起，本版使用包名 `com.torry.turbochat`，与旧包名 `com.example.gemma4mnn` 的应用分别安装。旧应用的模型、对话和设置仍保留在旧应用中；本版首次安装使用全新数据目录。

### 1. 安装应用

已有用户请沿用原包名和兼容的签名身份覆盖安装，保留已有对话、模型及设置。

从 [Releases](https://github.com/Torry2022/turbo-ai-lab-harmonyos/releases) 下载 HAP 压缩包，解压后安装到设备。调试签名包仅适用于签名范围内的设备；其他设备需下载未签名 HAP，使用自己的开发者账号签名。详细步骤见[从 HAP 直接安装](#从-hap-直接安装)。

<details>
<summary>从源码构建</summary>

Windows 下请将源码放在不含空格的路径中，例如 `D:\DevCode\turbo-ai-lab-harmonyos`。当前构建工具在含空格的路径下可能漏打包 `libMNN.so`；构建成功后仍应检查 HAP 的 `libs/arm64-v8a/`。

安装 DevEco Studio 和项目要求的 HarmonyOS SDK。克隆后用 IDE 打开工程并完成依赖同步，登录华为开发者账号，配置自动签名，再运行到真机。

```sh
git clone https://github.com/Torry2022/turbo-ai-lab-harmonyos.git
cd turbo-ai-lab-harmonyos
```

已配置 SDK、Node.js、ohpm 和签名的命令行环境可执行：

```sh
npm install
ohpm install
node ./node_modules/@ohos/hvigor/bin/hvigor.js assembleHap --no-daemon
hdc install -r entry/build/default/outputs/default/entry-default-signed.hap
```

模型权重需要单独下载。按需重新编译 MNN 的方法见[推理后端与性能](#推理后端与性能)。

</details>

### 2. 安装模型

App 和 HAP 均不内置模型权重。打开 App → 模型页 → 模型广场，或选 Qwen3-4B-Instruct、MiniCPM5-1B、Gemma-4-E2B-it 后点击加载，App 会引导从 ModelScope 下载到沙箱。

下载中断后可从已确认的数据块继续，当前未完成的数据块会重新下载。模型来源提供 SHA-256 时，App 会在下载完成后校验内容。旧版留下的未校验分片会重新下载，已安装模型仍可继续使用。

下载时可以收起窗口，切换页面后仍可从悬浮按钮查看进度或暂停。重新打开 App 后，未完成的任务会显示为暂停，点「继续下载」即可接着下载。收起窗口后完成的下载会弹出提示，点悬浮按钮上的绿勾可打开模型页的对应分类。

| 模型 | 大小 | 能力 |
|------|------|------|
| Qwen3-4B-Instruct | ~2.5 GB | 文本 |
| Gemma-4-E2B-it | ~3.7 GB | 文本 + 图片 |
| MiniCPM5-1B (BF16) | ~2.1 GB | 文本 |

### 3. 开始聊天

模型加载完成后回到聊天页，发送消息即可。Qwen3-4B-Instruct 是默认文本模型，MiniCPM5-1B 支持展示思考块（`<think>`），Gemma-4-E2B-it 支持图片输入。

外接键盘在聊天输入框中使用 Enter 发送、Shift+Enter 换行；中文输入法选词优先由输入法处理。Ctrl+N 开始新对话，Esc 可退出输入或关闭可取消的弹窗，不会退出 App。软键盘仍通过发送按钮发送。宽窗口下聊天区域居中限宽，软键盘弹出时缩小内容区，保留顶栏和底部输入栏。

### 使用 Turbo CLI

打开 Turbo AI Lab，在「API 服务」启用「命令行控制」。在仓库目录运行 `python scripts/turbo.py --help` 查看命令。CLI 可以导入四类兼容的本地模型、加载已安装模型、管理本机 API，并发起对话、决策、向量和重排请求。设备选择、密钥和示例见[设备操作指南](docs/agent-device-guide.md#用-cli-操作-app)。

## 功能

Turbo AI Lab 是面向 HarmonyOS NEXT 的本地 AI 应用，能够在手机、平板和 PC 上直接运行多种 MNN 模型。它以本地对话为主要使用方式，同时提供模型管理、运行监控和对外服务能力，让用户既能直接使用设备上的 AI，也能将端侧推理接入自己的应用与工作流。模型推理在设备端完成，安装模型后主要功能无需联网。

### 本地对话

- 通过 MNN 在设备上运行文本与多模态大模型。模型安装完成后，无需联网即可进行文字对话、图片问答和连续追问。兼容的视觉模型可在同一轮接收多张图片。
- 回答以流式方式生成，可呈现 Markdown、代码、公式、表格和思考内容。支持深度思考设置和离线普通话语音输入。
- **数学公式**。内置 MathJax 离线排版，支持行内公式、独立公式和常见 AMS 数学语法，聊天与分享图均可显示。复制回答保留 LaTeX 源码，不支持的语法保留原文。
- 支持停止生成、编辑问题和重新生成。停止、超时或达到输出上限时保留已有正文，重新生成的回答可以作为不同版本切换和继续追问。

### 上下文和历史

- 对话、图片和回答版本保存在本机，可搜索标题、正文和旧版回答，也可重命名、删除或从任意回答创建独立分支。
- 应用按照模型模板计算实际输入 Token，在可用容量内保留最近的完整问答，并为回答预留空间。连续文字对话可复用匹配的 KV 缓存，最近一次回答实际使用的上下文及省略原因可以直接查看。
- 消息图片支持发送前预览、全屏查看、缩放和拖动。图片随原消息保存，重新打开对话后仍可围绕原图继续提问。
- 可选择一轮或多轮问答生成深浅色分享图，保存到相册或调用系统分享。对话还可导出为 Markdown 或包含图片的 ZIP，完整历史支持备份和恢复。

### 模型管理

- 模型广场汇集 MNN 官方目录和补充模型源，可按对话、决策、向量和重排分类浏览与下载，对话模型还可按能力筛选。下载任务支持暂停、继续和跨页面查看进度，应用重新打开后可恢复未完成任务。
- 四类模型都可在对应分类的「模型管理」中从文件夹或 ZIP 导入兼容包，也可扫描已推送的目录。应用分别管理四类模型的安装、加载和释放，并支持调整模型顺序。
- 可设置推理线程、生成参数、深度思考和启动时自动加载。模型页显示当前已加载模型、实际运行配置、内存占用和本机加载记录。

### 端侧模型能力

- 对话模型用于文本与图片问答。决策模型可进行选择、评分和是非判断，并提供独立的试用界面。
- 向量模型将单条或批量文本转换为向量，重排模型按照问题与候选文本的相关性重新排序，可供检索、知识库及其他本地应用调用。

### API 服务

- 向其他应用提供 OpenAI 兼容的 Chat Completions 与 Responses 接口，以及决策、向量、重排、模型列表和运行状态接口。聊天接口支持流式输出、图片输入、实际 Token 统计和思考内容。
- 服务提供内置接口文档、调用示例、请求日志和可选鉴权，可通过局域网访问，也可使用 HDC 转发到断网设备。
- Turbo CLI 可从电脑加载和释放模型、启停服务、发起推理及查看状态，并可同时控制多台通过 USB 或网络调试连接的设备。

### 运行观测

- 监控页集中显示模型状态、CPU、应用与系统内存、设备温度和存储占用。聊天页同步显示当前模型和关键运行状态。
- 每个回答版本均可查看首字时延、预填充与解码耗时、生成速度、Token 数、线程及生成参数。运行记录可复制为纯文本，也可导出为 JSON。
- 已加载的对话模型可以直接做推理测速。历次结果按时间保存，可按模型筛选，也可选择两条记录对照同设备上的运行表现。

### 多端部署

- 同一套应用适配手机、平板和 PC，根据窗口宽度切换导航、历史侧栏、内容分栏和弹窗布局，并支持浅色、深色和跟随系统外观。
- 界面同时适配触控、鼠标和外接键盘。宽屏提供侧栏与快捷操作，键盘支持常用发送和新建对话快捷键，消息内容可按用途复制正文、Markdown 或代码。

## 截图

Pura 70 Pro+ 浅色模式真机截图，使用 v2.6.0。

<table width="100%">
  <tr>
    <th width="25%">聊天</th>
    <th width="25%">模型</th>
    <th width="25%">API 服务</th>
    <th width="25%">监控</th>
  </tr>
  <tr>
    <td width="25%"><img src="docs/images/chat.png" alt="聊天" width="100%"></td>
    <td width="25%"><img src="docs/images/models.png" alt="模型" width="100%"></td>
    <td width="25%"><img src="docs/images/service.png" alt="API 服务" width="100%"></td>
    <td width="25%"><img src="docs/images/monitor.png" alt="监控" width="100%"></td>
  </tr>
</table>

MateBook Pro S 最大化窗口全屏截图，使用 v2.6.0。

![PC 对话与历史栏](docs/images/pc-chat.png)

<details>
<summary>PC 模型配置与手机模型广场</summary>

![PC 模型配置](docs/images/pc-models.png)

<img src="docs/images/model-gallery.png" alt="手机模型广场" width="360">

</details>

<details>
<summary>平板横屏对话与模型配置</summary>

MatePad Edge 浅色模式真机截图，使用 v2.6.0。

![平板对话](docs/images/tablet-chat.png)

![平板模型配置](docs/images/tablet-models.png)

</details>


## OpenAI 兼容 API 服务

进入“服务”页，设置端口并按需启用应用生成的 API Key 后启动服务。页面会显示形如 `http://192.168.1.126:8080` 的局域网地址。聊天、决策、向量和重排接口共用同一服务地址，无需切换服务模式。各推理接口需先加载对应模型；切换或释放模型不会关闭 API 服务，模型未就绪时相应请求会返回明确提示。

在 Cherry Studio 中添加 OpenAI 兼容服务时，填写页面显示的根地址，不要手动追加具体端点；如已启用 API Key，再填写同一密钥，然后获取模型列表。服务提供以下端点：

- `GET /v1/models`
- `POST /v1/chat/completions`
- `POST /v1/responses`
- `POST /v1/decisions`
- `POST /v1/rerank`
- `POST /v1/embeddings`
- `GET /turbo/runtime`

推理请求一次处理一个。忙碌时返回 HTTP 409，不进入等待队列；模型列表与运行状态仍可查询。

服务页顶部的“接口文档”可查看接口清单；点击日志条目可查看和复制完整内容。服务内容显示实际已加载的模型，未加载时显示“未加载”。

手机底栏和窄侧栏的入口显示为“API 服务”；宽侧栏显示“服务”，并保留“本地 API”副标题。

服务页会显示服务启停、请求路径、模型参数、响应状态、耗时和输出规模等运行日志，不记录 API Key、提示词或回答正文。

宽窗口下，服务设置与 API 日志并排显示；缩窄窗口后恢复单栏，已启动的服务不会因布局切换而重启。

<details>
<summary>图片输入、协议限制与后台运行</summary>

服务最多保持 16 个连接，单个请求须在连接后 15 秒内接收完成，总大小不超过 1 MiB。单次发送等待超过 30 秒或待发送数据超过 4 MiB 时会关闭连接，聊天和重排任务会收到取消请求。接收期限不用于限制模型的正常推理时间。

PC/二合一设备在 API 服务开启或模型执行任务时，按需申请系统后台计算任务，结束后释放，系统会显示对应通知。应用切入后台后会尝试减少系统省电策略对计算的限制，返回前台或任务结束后恢复默认策略；后台推理速度仍受系统调度影响，可能明显低于前台。普通手机和平板的计算后台需要额外系统授权，当前应保持应用在前台使用推理与 API 服务。模型下载使用独立的数据传输后台任务，暂停或结束时释放。切出应用时保存对话检查点，返回后保留原状态。

兼容的视觉模型支持一轮发送多张图片，按选取顺序保存。重新打开对话后，可以继续追问指定图片。应用按模型模板计算实际输入 Token，为回答预留空间，并在模型和端侧预算内保留最近的完整问答。图片累积到单次请求容量时，较早的图片问答会从本次上下文省略，仍可在对话记录中查看。

聊天 API 支持文本、图片输入和当前已加载的聊天模型，同一时间处理一个生成请求。对于带 `<think>` 的模型，`/v1/chat/completions` 会将思考过程放入 `reasoning_content`，`/v1/responses` 会返回独立的 reasoning 输出项，最终回答仍保留在常规文本字段中。非流式聊天响应的 `usage` 使用运行时的实际输入与输出 Token 计数，流式请求可通过 `stream_options.include_usage: true` 获取结束时的统计分片。计数不可用或输出只能估算时，非流式聊天响应不返回 `usage`，流式统计分片的 `usage` 为 null；Responses 在计数不完整时返回 `usage: null`，目前包含思考内容的 Responses 也采用这一处理。服务随 App 运行，App 退出后停止。客户端可在同一设备上通过回环地址访问，也可通过局域网地址或 HDC 端口转发访问。

加载支持图片的模型后，`/v1/chat/completions` 可在用户消息的 `content` 数组中传入 `text` 和 `image_url`，`/v1/responses` 对应使用 `input_text` 和 `input_image`。图片可使用 PNG、JPEG、WebP 的 Base64 Data URL，或可直接访问的公网 HTTP/HTTPS 地址。兼容的视觉模型支持在一条用户消息里传入多个图片项，按出现顺序处理。多轮请求需要由客户端按原顺序携带图片与历史消息。远程图片上限 10 MiB，下载时限 30 秒，最多跳转 3 次，原始图片不超过 4000 万像素。每次请求中，缩放后的图片合计最多 512 万像素。API 请求体上限为 1 MiB，较大图片可使用 URL。图片与文字共同计入输入 Token 数。模型配置声明上下文容量时，超限的图片 API 请求会返回错误，由客户端调整输入或减少预留输出。

用户消息示例

```json
{
  "role": "user",
  "content": [
    { "type": "text", "text": "请概括这张图片的内容" },
    { "type": "image_url", "image_url": { "url": "https://example.com/image.png" } }
  ]
}
```

达到输出上限时，Chat Completions 返回 `finish_reason: length`，Responses 返回 `status: incomplete` 和 `max_output_tokens` 原因。取消、超时或生成失败会明确返回错误，Responses 流以 `response.failed` 结束。

| 能力 | 当前支持情况 |
| --- | --- |
| 文本消息、流式输出、输出上限、温度、Top-P | 支持 |
| 思考与正文分开返回 | 支持 |
| 工具调用、JSON 模式和 JSON Schema | 返回明确的不支持错误 |
| Responses 的历史响应 ID、服务端会话、后台任务和保存 | 返回明确的不支持错误 |
| 自定义停止序列、随机种子和一次生成多个答案 | 暂不支持 |

</details>

### 设备离线时通过 USB 使用 API

用数据线连接电脑并打开设备的 USB 调试。在 Turbo 中加载对话模型，然后在「API 服务」页启动服务。「命令行控制」开关用于 Turbo CLI。

电脑上的 API 客户端访问 `http://127.0.0.1:18080/v1`。在 `fport` 命令中，第一个端口 `18080` 在电脑上。改用其他空闲端口时，客户端地址也要改成对应端口。第二个端口 `8080` 在鸿蒙设备上，必须与 Turbo「API 服务」页显示的端口一致。HDC 会沿 USB 转发请求，设备无需接入 Wi-Fi 或局域网。

用 PowerShell 7.2 或更新版本执行以下示例。将 `DEVICE_ID` 替换为 `hdc list targets -v` 列出的 USB 设备 ID。出现 `TURBO_API_KEY` 提示时，输入 Turbo「API 服务」页的 API Key。未开启鉴权时直接按 Enter。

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

将 `CHAT_MODEL_ID` 换成上一步返回的已加载对话模型 ID，在同一个终端发送请求。若列表为空，先在 App 中加载对话模型。

```powershell
$body = @{
    model = 'CHAT_MODEL_ID'
    messages = @(@{ role = 'user'; content = '只回复一个数字：8 加 4 等于多少？' })
    max_tokens = 128
    stream = $false
} | ConvertTo-Json -Depth 5 -Compress

$reply = Invoke-RestMethod -Method Post -Uri "$base/chat/completions" `
    -Headers $headers -ContentType 'application/json; charset=utf-8' `
    -Body $body -NoProxy -TimeoutSec 90
$reply.choices[0].message.content
```

这一条请求在断网的 MatePad Edge 上实测返回了 `12`。用完后删除本次转发规则。

```powershell
hdc -t $device fport rm tcp:18080 tcp:8080
```

其他 OpenAI 兼容客户端也可以使用 `http://127.0.0.1:18080/v1`。断网时可用 Base64 数据 URI 发送图片。模型离线推送和安装见[设备操作指南](docs/agent-device-guide.md)。

### 运行状态

`GET /turbo/runtime` 返回 CPU、内存、温度、线程、存储占用和聊天模型状态，沿用服务鉴权，生成期间也可查询，无需打开监控页。数值均带明确单位和采样时间；监控页和聊天状态栏的应用内存统一采用 RSS（常驻内存）。接口也提供最近一次 API 对话生成的参数与耗时记录，不含对话正文。字段与示例见[运行状态 API](docs/runtime-api.md)。

### 向量 API

在模型页选择“向量”，从模型广场下载并加载模型，再调用 `POST /v1/embeddings`。模型来源包括 MNN 官方目录和补充的 BGE-small-zh-v1.5 模型包。

`input` 可为一条文本或最多 64 条文本的数组，每条最多 512 tokens。返回浮点向量，顺序与输入一致，`usage.prompt_tokens` 为实际输入 Token 总数。向量维度由模型决定，当前支持 `encoding_format: "float"`。

```json
{ "input": ["本地语义检索", "将文本转换为向量"], "encoding_format": "float" }
```

### 决策 API

在模型页的“决策模型”分类选择并加载模型，再通过 `/v1/decisions` 调用。同一时间加载一款决策模型，切换前先释放当前模型。对话、决策、向量和重排模型分别管理，API 服务保持开启。

Laya 和 H2O-Lightning 均可从模型广场的“决策模型”分类下载，安装后在模型页选择并加载。H2O-Lightning 提供 INT4 和 INT8，点击“选择版本”可查看下载大小和安装状态。

H2O-Lightning 支持只保留 255 个候选标签输出的模型包，可降低加载内存需求。模型包的输出格式须与决策封装匹配，转换方法见 [H2O 决策封装](scripts/h2o/README.md)。

`POST /v1/decisions` 支持 `choice`、`score` 和 `boolean` 任务。省略 `model` 时使用已加载的决策模型，也可填写 `GET /v1/models` 返回的模型 ID。H2O-Lightning 还支持通过可选的 `image` 字段传入 PNG、JPEG 或 WebP 的 Base64 数据 URI，在试用窗口中可直接添加图片。整个请求体上限为 1 MiB。返回的候选概率保留各模型的计算规则及数值精度。H2O 响应的 `metadata.input_tokens` 提供实际输入词元数，包含提示词模板和选项。`metadata.cpu_threads` 返回运行时校验的实际 CPU 线程数。决策模型的线程数可在模型页“运行配置”中调节，修改后点击“重新加载”生效。评分结果为各等级按概率加权的期望值。服务页“调用说明”提供请求示例。

## 从 HAP 直接安装

使用自动化工具安装或操作设备时，可查阅[设备操作指南](docs/agent-device-guide.md)。

[Releases](https://github.com/Torry2022/turbo-ai-lab-harmonyos/releases) 提供签名 HAP（仅限当前 profile 内设备）。使用 hdc 安装：

Release 同时提供包含 HAP、`LICENSE` 与 `NOTICE` 的 ZIP 包；使用 ZIP 时先解压再安装其中的 HAP。安装包不包含模型权重。

```sh
hdc install -r turbo-ai-lab-harmonyos-vX.Y.Z-signed.hap
```

也可通过[小白调试助手](https://github.com/likuai2010/auto-installer)侧载。调试签名包仅限当前 profile 内设备；其他设备请下载未签名包自行签名。

## 模型管理

在模型页选择对话、决策、向量或重排，再从对应分类安装、导入和加载兼容模型。四类模型分别管理，共用同一 API 服务。

- **模型广场**：按分类浏览和下载模型。默认使用魔搭；部分模型可选择 Hugging Face 或魔乐，换源后从所选仓库重新下载。随包目录可离线浏览，在线刷新会更新目录和简介。能力标签用于筛选，不代表所有模型均已通过实机验证。
- **选择文件夹导入**：通过系统选择器选择一个完整 MNN 模型目录。App 会检查可用存储空间，将文件复制到沙箱并校验，不修改原目录；若无法打开选择器，可重试或改用压缩包导入。
- **导入 ZIP**：选择结构完整的 MNN 模型目录压缩包。导入前检查暂存空间，解压仍需额外空间；失败提示区分复制、解压、校验与保存阶段。ZIP 导入没有固定的 2 GB 大小限制，实际可导入大小取决于系统支持和可用存储空间。
- **手动推送模型目录**：适合大模型、离线导入或 ZIP 导入失败时使用。推送后在模型页的「模型管理」中扫描注册。

下载前会按模型类型检查配置和所需文件，并固定所选仓库的文件版本；已确认配置异常的包会提示具体原因。对话与向量目录来自 MNN 官方目录，并保留补充模型；决策和重排的支持范围见下表。

在模型页选择对应分类，打开「模型管理」即可从文件夹或 ZIP 导入，也可扫描已推送的目录。电脑端可用 `turbo model import LOCAL_DIRECTORY --type TYPE` 完成传输和注册。各分类支持以下本地模型包。

| 模型类型 | 可导入的模型包 |
| --- | --- |
| 对话 `chat` | 完整的 MNN 对话模型包，含对话配置、分词器及权重。多模态模型还需配套视觉文件。 |
| 决策 `decision` | 与广场同规格的 Laya FP16 包，或符合 H2O-Lightning v1.4.2 决策格式的完整 MNN 包。 |
| 向量 `embedding` | 可识别的 MNN 文本编码器包，如广场中的 BGE 和 GTE。单独的编码器图加外部分词器无法直接导入。 |
| 重排 `rerank` | 仅支持已适配的 MNN 官方 Qwen3-Reranker 0.6B、4B、8B 模型包。导入时核对模型图指纹和权重大小；加载后可调用 [`/v1/rerank`](docs/rerank-api.md)。 |

各分类的推送目录和命令见[设备操作指南](docs/agent-device-guide.md#准备与导入模型)。

### 手动推送对话模型目录

命令中的 `DEVICE_ID` 替换为 `hdc list targets` 列出的目标设备 ID。

推送的模型目录必须是 **MNN 格式**，即通过 MNN `llmexport.py` 从 HuggingFace 权重导出的目录，包含 `config.json`、`llm_config.json`、tokenizer 文件、`llm.mnn`、`llm.mnn.weight` 等。原始 HuggingFace safetensors、GGUF、MLX 权重不能直接使用。

#### 内置模型目录备用推送

以下命令可推送预置模型的完整目录，适用于 App 内下载不可用或需要离线导入的情况。

```sh
cd models
hdc -t DEVICE_ID file send -b com.torry.turbochat gemma-4-E2B-it-MNN /data/storage/el2/base/haps/entry/files/
hdc -t DEVICE_ID file send -b com.torry.turbochat MiniCPM5-1B-MNN /data/storage/el2/base/haps/entry/files/
hdc -t DEVICE_ID file send -b com.torry.turbochat Qwen3-4B-Instruct-2507-MNN /data/storage/el2/base/haps/entry/files/
```

> `-b` 指定 bundle 名称，是写入 App 沙箱的必需参数。

#### 导入模型目录手动推送

首次手动推送前，先在“模型 → 对话 → 模型管理”中点一次“扫描已推送目录”，创建 `model-imports/`。完整传输后再扫描注册。

如果 App 内导入大 zip 包失败，可以绕过 zip 解压，直接用 `hdc` 推送 MNN 模型目录，并在 App 内扫描注册。

**要注册为导入模型**：

1. 准备一个完整的 MNN 模型目录。目录中应包含 `config.json`、`llm_config.json`、`llm.mnn`、`llm.mnn.weight`、tokenizer 文件等。
2. 以下示例使用 `models/Qwen3-4B-Instruct-2507-MNN`；模型也可放在其他位置，从其父目录执行推送即可。
3. 从模型目录的父目录执行推送命令：

   ```sh
   cd models
   hdc -t DEVICE_ID file send -b com.torry.turbochat Qwen3-4B-Instruct-2507-MNN /data/storage/el2/base/haps/entry/files/model-imports/
   ```

4. 查看真机沙箱中的目录结构，确认关键文件完整：

   ```sh
   hdc -t DEVICE_ID shell -b com.torry.turbochat ls -la /data/storage/el2/base/haps/entry/files/model-imports/Qwen3-4B-Instruct-2507-MNN
   ```

   目录中应能看到 `config.json`、`llm_config.json`、`llm.mnn`、`llm.mnn.weight` 和 tokenizer 文件。

5. 在模型页选择「对话」，往下找到「模型管理」。
6. 点击“扫描已推送目录”。App 会检查目录中的配置、权重和对话模板，将兼容的模型加入列表。
7. 在模型列表中选择新增的导入模型并加载。

无论通过文件夹、zip 还是目录扫描导入，App 都会读取 `llm_config.json` 中的 `is_visual` 自动识别图片能力。导入时自动生成简短的显示名称，尽量保留模型代数、参数量、`VL` 等变体和量化标记。已有名称保持不变；如需重新生成，可在导入模型配置中清空短名称后保存。

扫描只识别 `model-imports/` 下的一级子目录；目录名不要包含 `/`、`\` 或 `..`。在 Windows 终端中建议从模型目录的父目录执行 `hdc file send`，避免把更多上级路径或反斜杠写入 App 沙箱。若你的模型不在仓库 `models/` 下，也可以 `cd` 到该模型目录的父目录后再推送。

App 在模型广场下载、预置模型安装和导入模型扫描时统一检查对话模板。优先使用模型配置中的 `jinja.chat_template`；旧包提供完整的标准 ChatML 角色模板或可识别的 ChatML 提示模板时，App 会自动补全对应的 Jinja 模板。未能识别的格式会提示模板不兼容，可补全模型自身的 Jinja 模板后重新导入。

## PC 侧下载模型脚本

```sh
# Qwen3-4B-Instruct（约 2.5 GB）
./scripts/download_qwen3_4b_mnn.sh

# Gemma-4-E2B-it（约 3.7 GB）
./scripts/download_gemma4_e2b_mnn.sh

# MiniCPM5-1B BF16（约 2.1 GB）
./scripts/download_minicpm5_1b_mnn.sh
```

指定输出目录：

```sh
./scripts/download_minicpm5_1b_mnn.sh /path/to/MiniCPM5-1B-MNN
```

需要 Python modelscope 包：`pip install modelscope`。

## 模型格式说明

App 使用 **MNN 模型目录**格式。内置模型当前从 ModelScope 下载：Qwen3-4B-Instruct 和 Gemma-4-E2B-it 来自 [MNN 官方](https://modelscope.cn/organization/MNN)，MiniCPM5-1B BF16 来自 [TorryJi](https://modelscope.cn/models/TorryJi/MiniCPM5-1B-MNN-BF16)。原始 HuggingFace 权重需要经 MNN `llmexport.py` 转换后才能使用。

## 推理后端与性能

在模型页的“当前已加载”卡片中，点击“推理测速”，可以用固定提示词测试当前对话模型。在“模型列表”右上方打开“测速记录”，记录默认按完成时间倒序排列，可以按模型筛选。单条记录可点开查看，使用“对照”可选择两条记录，切换筛选时会保留已选记录。主卡显示首字时延（TTFT）、解码速度和应用内存峰值（MiB）。记录详情还保存每轮的请求总耗时、预填充和解码耗时，以及实际线程、输入和输出 Token 数。

模型加载失败时，可以在弹窗中重试或复制诊断信息。如果应用在加载过程中退出，重新打开后可在模型页选中对应模型，查看上次加载中断的详情。

当前版本使用 **MNN CPU 后端**进行本地推理，尚未接入 GPU / NPU 后端。四类模型均可在模型页“运行配置”中调节 CPU 推理线程数。范围从 1 到设备在线逻辑 CPU 数，最多 16；聊天和重排默认 6，决策和向量默认 4。四类模型均可在加载后调整配置，点击“重新加载”统一应用修改，应用会完成旧模型的释放和重新加载。生成参数和深度思考设置用于下一次生成，无需重载模型。

如需自行编译 MNN，请使用上述固定提交及仓库中的构建脚本：[PowerShell](scripts/build_mnn_ohos.ps1) 或 [Shell](scripts/build_mnn_ohos.sh)。源码目录可分别通过 `-MnnRoot` 参数或 `MNN_ROOT` 环境变量指定，构建版本及补丁信息记录在 `BUILD_INFO.json` 中。

端侧 LLM 解码包含 token-by-token 的串行阶段，实际吞吐还会受到内存带宽、缓存争用和系统温控影响。首字时延（TTFT）使用单调时钟，计至应用收到首个实际模型输出，思考内容计入。聊天从开始处理请求时起算，包含上下文和图片准备。推理测速从每轮调用生成接口时起算。聊天气泡的生成速度按 App 接收首段有效文本至请求完成的时间估算。模型页的解码速度按 MNN 内部相邻 Token 的就绪时间计算。App 估算 TPOT 放在导出记录中，单位为 ms/Token。重新分词估算的输出 Token 数及对应速率会标注“约”。评估推理性能时，可同时观察应用 CPU、应用内存和电池温度。各层的指标和 API 实测方式见[推理测速与输出计时](docs/inference-performance.md)。

## 架构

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

对话、决策、向量和重排共用 MNN CPU 运行库，由共享执行许可协调模型任务，各类模型可独立保留在内存中。安装、导入、目录预检与加载记录由 ArkTS 服务层管理，局域网 API 复用相同的推理路径。详细说明见[核心推理链演进](docs/architecture/core-inference-evolution.md)。

## 原生接口

ArkTS 通过 `libentry.so` 访问 Native 推理层，完整函数签名与返回类型统一维护在[类型声明](entry/src/main/cpp/types/libentry/Index.d.ts)中。

- 对话生成先准备实际输入，再执行文本、原始 Prompt 或图片推理，返回文本、停止原因、Token 计数和 Native 耗时。
- Laya 与 H2O 分别提供加载、决策和释放操作；重排服务封装加载、评分、取消与释放。
- 向量服务通过 `embeddingAsync` 加载模型、编码文本和释放模型，返回向量及实际输入 Token 数。
- 接口同时提供线程信息、生成取消与诊断控制，由 ArkTS 服务层协调执行占用和模型生命周期。

## 测试与调试

[主机回归 CI](.github/workflows/host-regression.yml) 在推送到 `main` 或向 `main` 提交 PR 时运行，覆盖聊天历史、自动命名、消息复制、模型导入和 API 状态等逻辑，以及模型目录工具。也可在 Actions 页面手动运行。

完整的模块验收、真机组合和记录方式见[测试与验收清单](docs/testing.md)。

这些测试在电脑上执行，使用模拟的系统接口，无需模型权重或真机。ArkTS 编译、HAP 构建、签名和真机验收仍通过 DevEco Studio 完成。

需要排查文字生成问题时，可在设置中临时开启正文诊断，通过 hdc 查看最近一次请求、回答与生成参数。记录默认关闭，关闭、重启或删除对话时清除；图片、决策和重排请求不记录正文。

命令中的 `DEVICE_ID` 替换为 `hdc list targets` 列出的目标设备 ID。

```sh
hdc -t DEVICE_ID shell -b com.torry.turbochat cat /data/storage/el2/base/haps/entry/files/raw_output_debug.txt
```

## 许可证

本仓库源码使用 Apache-2.0 许可证。

MNN Runtime 和模型权重遵循各自上游许可证或模型卡说明。本仓库和 Release HAP 均不提交模型权重，用户通过模型广场、脚本或手动推送获得的模型文件需自行遵守对应来源的使用条款。

- [H2O-Lightning-4B-MNN-INT8](https://modelscope.cn/models/TorryJi/H2O-Lightning-4B-MNN-INT8)
- [Laya-Multilingual-MNN-FP16](https://modelscope.cn/models/TorryJi/Laya-Multilingual-MNN-FP16)
- [MNN](https://github.com/alibaba/MNN)
- [Qwen3-4B-Instruct-2507-MNN](https://modelscope.cn/models/MNN/Qwen3-4B-Instruct-2507-MNN)
- [Gemma-4-E2B-it-MNN](https://modelscope.cn/models/MNN/Gemma-4-E2B-it-MNN)
- [MiniCPM5-1B-MNN-BF16](https://modelscope.cn/models/TorryJi/MiniCPM5-1B-MNN-BF16)
- [MNN-Pocket-0.3B-MNN（INT4）](https://modelscope.cn/models/MNN/MNN-Pocket-0.3B-MNN)

## 项目来源与演进

本项目起步于 [Turbo1123/turbo-ai-chat-harmonyos](https://github.com/Turbo1123/turbo-ai-chat-harmonyos)。上游仓库最初的两个提交打通了 ArkTS → N-API → C++ → MNN 的端侧推理链路，实现了 Gemma 4 的文本生成、流式输出和多轮对话，为后续开发提供了可运行的基础。

在保留这条基础链路的同时，本仓库将原先面向 Gemma 4 的实现逐步扩展为可加载兼容 MNN 模型目录的通用推理能力，接入了从 ArkTS 到 MNN 的完整图片输入链路，并完善了生成控制、停止原因、token 统计、模型目录校验和生命周期管理。在应用层，项目继续加入模型切换与导入、在线模型广场、离线语音输入、运行监控、OpenAI 兼容局域网 API。

本仓库现已脱离原 fork network，由当前仓库独立维护，但仍完整保留上游提交历史、Apache-2.0 许可证和相关来源说明。上游基线、核心链路的演进过程及对应提交见[核心推理链演进说明](docs/architecture/core-inference-evolution.md)，文件修改声明见 [`MODIFICATIONS.md`](MODIFICATIONS.md)；完整代码差异可查看 [`f946a84...main`](https://github.com/Torry2022/turbo-ai-lab-harmonyos/compare/f946a842...main)。

## 致谢

感谢 [Turbo1123](https://github.com/Turbo1123) 开源最初的 [Turbo AI Chat](https://github.com/Turbo1123/turbo-ai-chat-harmonyos) 工程，为本项目的后续开发提供了起点。

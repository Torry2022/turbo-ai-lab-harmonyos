# Turbo AI Lab 设备操作指南

供拿到仓库链接后协助操作设备的 AI 助手使用。先确认用户希望完成的任务，从对应章节开始。已经安装 App 的设备可以直接查模型或 API。

| 目标 | 从这里开始 |
| --- | --- |
| 确认连接和已装版本 | [识别设备](#识别设备) |
| 下载、签名或升级 App | [下载与安装](#下载与安装) |
| 了解 App 的常用入口 | [在 App 中操作](#在-app-中操作) |
| 用电脑命令加载模型和推理 | [用 CLI 操作 App](#用-cli-操作-app) |
| 给断网设备添加模型 | [准备与导入模型](#准备与导入模型) |
| 从电脑、设备或其他程序调用 | [调用 API](#调用-api) |
| 判断结果或处理错误 | [验收和排查](#验收和排查) |

## 从仓库开始

- 给到 GitHub 链接或 `Torry2022/turbo-ai-lab-harmonyos` 时，使用该仓库的 README 和本指南。只给 `turbo-ai-lab-harmonyos` 或旧名 `turbo-buddy-harmonyos`、`turbo-ai-chat-harmonyos` 时，默认使用 [Torry2022 的仓库](https://github.com/Torry2022/turbo-ai-lab-harmonyos)。用户明确指定另一个仓库或版本时，以用户指定为准。
- 根据上表定位任务，再查 `hdc list targets` 和目标设备上的 App。已安装且支持目标操作时可直接使用。连接多台设备时，先按名称或 ID 确定用户指定的设备。安装、启动、加载模型和启停服务均以用户交代的任务为准。
- CLI 脚本在 `scripts/turbo.py`，Windows 启动器在 `scripts/turbo.cmd`。优先搭配同一 tag 或同一提交构建的 HAP。使用已安装的 App 时，先用 `status --json` 确认 `protocol` 为 `1`、`ready` 为 `true`，再检查 `features`。同一个版本号可能对应不同构建。
- 需要安装时，查目标仓库的 Release 附件和校验清单。最新 Release 缺少所需功能时，可先使用 App 界面已有的入口，或经用户同意后从包含该功能的提交构建 HAP。缺少签名配置，或首次启用命令行控制时，请用户在本机完成对应操作。

从源码构建时，Windows 工作目录应避免空格。当前构建工具可能在含空格的路径下漏打包原生运行库。签名安装前检查 HAP 中包含 `libs/arm64-v8a/libMNN.so`，不能只以构建成功为准。

## 识别设备

先运行 `hdc list targets`。用户指定了设备时，后续命令都通过 `hdc -t DEVICE_ID` 指定它。下文的 `DEVICE_ID`、文件名、端口和模型 ID 均按当前设备替换。仅有 USB 或网络调试连接，并不表示设备当前空闲。

用 `hdc -t DEVICE_ID shell bm dump -n com.torry.turbochat` 核对是否已安装及其版本。当前包名是 `com.torry.turbochat`，入口为 `EntryAbility`。只要现有版本支持目标功能，就可以直接使用。用户要求切到 App 时运行：

```sh
hdc -t DEVICE_ID shell aa start -a EntryAbility -b com.torry.turbochat
```

## 下载与安装

- 从当前仓库的 [GitHub Releases](https://github.com/Torry2022/turbo-ai-lab-harmonyos/releases/latest) 查询最新正式版本。自动化可使用 GitHub 的 [`GET /repos/{owner}/{repo}/releases/latest`](https://docs.github.com/en/rest/releases/releases#get-the-latest-release)。在返回的 `assets` 中，用 `browser_download_url` 下载唯一匹配的 `turbo-ai-lab-harmonyos-<tag>-unsigned.hap`（旧版附件也可能使用 `turbo-buddy-harmonyos-<tag>-unsigned.hap` 或 `turbo-ai-chat-harmonyos-<tag>-unsigned.hap`，以该 Release 的附件名为准）与同一 Release 的 `SHA256SUMS`。GitHub 自动生成的源码压缩包只是源码。若用户指定了版本，查询对应 tag 的 Release。
- 将未签名 HAP 的 SHA-256 和清单中同名文件的值比对。PowerShell 可用 `Get-FileHash -Algorithm SHA256`。核对版本、包名和目标设备后再签名。
- 使用 DevEco SDK 的 [`hap-sign-tool sign-app`](https://developer.huawei.com/consumer/cn/doc/HarmonyOS-Guides/ide-hmos-command-line-building-app/) 对下载的 HAP 签名，输出到另一个文件。需要本机已有的密钥库、密钥别名、应用证书和签名 Profile。调试 Profile 须匹配包名，包含目标设备。可复用 DevEco 已配置的签名材料。缺少材料时请用户在 DevEco 完成签名配置。签名密码和 API Key 由本机安全输入或读取，避免写进聊天、文档和日志。以下命令使用 Bash 环境变量。Windows PowerShell 的变量语法为 `$env:变量名`。

  ```sh
  java -jar "$HAP_SIGN_TOOL" sign-app -mode localSign \
    -keyAlias "$HAP_KEY_ALIAS" -signAlg SHA256withECDSA \
    -keystoreFile "$HAP_KEYSTORE" -keystorePwd "$HAP_KEYSTORE_PASSWORD" \
    -keyPwd "$HAP_KEY_PASSWORD" -appCertFile "$HAP_CERT" -profileFile "$HAP_PROFILE" \
    -inFile "$HAP_UNSIGNED" -outFile ./turbo-ai-lab-signed.hap
  ```

- 用下面的命令安装。覆盖升级须沿用设备上已安装版本的包名及兼容的签名身份。遇到签名冲突，保留原 App 和数据，并报告错误原因。

```sh
hdc -t DEVICE_ID install -r ./turbo-ai-lab-signed.hap
hdc -t DEVICE_ID shell bm dump -n com.torry.turbochat
```

安装成功后用包管理器回读版本。接口与设备菜单可能随版本变化，优先参照该 Release 对应的 README 和 App 实际界面。覆盖安装和启动是两个动作，按用户要求分别执行。

## 在 App 中操作

- 在「模型」页选择对话、决策、向量或重排。对应模型出现在列表后，还需选中并点击「加载当前模型」。切换分类不会释放已经加载的其他模型。运行配置的修改按界面提示在下次加载或重新加载后生效。
- 对话模型加载后，在「聊天」页开始文本对话。有图片能力的模型支持选图提问。决策模型可以从模型页点「进入决策」试用。
- 「API 服务」页顶部的「接口文档」可查请求格式和示例。「调用说明」会列出各类模型的准备要求。应用资源和设备状态可在「监控」查看。
- 手机点左上角 App 图标，选择「关于」。平板宽屏从侧栏进入「设置」，在底部选择「关于」。有桌面标题栏时，从「帮助」打开同一页面。关于页提供项目来源及离线可读的开源许可。

## 用 CLI 操作 App

电脑需要 Python 3.8 或更新版本，以及 DevEco SDK 的 HDC。HDC 未加入 PATH 时，可把 `TURBO_HDC` 指向其可执行文件。克隆或下载这个仓库后，可以直接运行 `python scripts/turbo.py --help`。在 Windows 上，把仓库的 `scripts` 目录加入本机 PATH 后也可运行 `turbo`。命令示例使用 `turbo`，可等价替换为 `python scripts/turbo.py`。

在目标设备上打开 Turbo，在「API 服务」页开启「命令行控制」，点击密钥框复制控制密钥。通过交互式密钥提示输入，或由用户将控制密钥设为当前终端的 `TURBO_CONTROL_KEY`。推理服务启用鉴权时，用同样方式提供单独的 `TURBO_API_KEY`。在本机交接密钥，避免出现在聊天、命令参数、脚本或日志。关闭命令行控制或点击「重新生成」后，旧控制密钥不能再发起命令。

通过 USB 或网络调试连接设备，断网时使用 USB。运行 `hdc list targets` 找到目标 ID，再用 `--device` 或 `TURBO_DEVICE` 指定。控制端只监听设备回环地址，推理服务也可以用 `api start --local` 限定在设备本机。

一台电脑可以同时操作多台设备。每台设备各自开启命令行控制。建议为每台设备开一个终端，分别设置 `TURBO_DEVICE` 和对应的 `TURBO_CONTROL_KEY`。设备开启 API 鉴权时，为该终端提供对应的 `TURBO_API_KEY`。CLI 会为每次调用单独创建和清理电脑端的 HDC 转发端口，两台设备都用默认的 `8080` 端口也可以并行调用。

```sh
turbo --device DEVICE_ID status --json
turbo --device DEVICE_ID model import ./Qwen3-0.6B-MNN --json
turbo --device DEVICE_ID model load IMPORT_RETURNED_MODEL_ID --threads 4 --wait --json
turbo --device DEVICE_ID api start --local
turbo --device DEVICE_ID chat "用一句话介绍自己。" --json
```

从导入结果的 `models[].id` 获取加载用的模型 ID。已有模型可先用 `model list --json` 查询。已手动推送的模型用 `model scan --type TYPE` 注册。加载结果包含请求线程数、实际生效线程数和当前模型 ID。完整参数用 `turbo <命令> --help` 查阅。一次导入结束后再发起下一次。CLI 传输中断后可再次执行同一条导入命令。

命令失败时返回非零退出状态，应用错误包含 `error.code` 和 `error.message`。`invalid_control_key` 表示需检查控制密钥。连不上时，检查 App 是否打开、命令行控制是否开启、对应设备的转发是否正常。App 正在读取目录时，可稍后再查 `status`。

| 任务 | 对应命令 |
| --- | --- |
| 查状态和已安装模型 | `status --json`、`model list --json` |
| 推送并注册模型 | `model import LOCAL_DIRECTORY --type TYPE`，或手动推送后用 `model scan --type TYPE` |
| 加载、重新加载或释放 | `model load`、`model reload`、`model unload`。用 `--type` 指定 `chat`、`decision`、`embedding` 或 `rerank` |
| 管理本机推理服务 | `api status`、`api start --local`、`api stop` |
| 调用推理 | `chat "问题"`（可加 `--image PATH`）、`decide REQUEST.json`、`embed "文本"`、`rerank "查询" "文档一" "文档二"` |

## 准备与导入模型

在模型页选中对应分类后，「模型管理」可导入文件夹或 ZIP，也可扫描已推送到该分类目录的模型。CLI 用 `model import LOCAL_DIRECTORY --type TYPE` 传输并注册。省略 `--type` 时按对话模型处理。

连接已有设备时，先运行 `turbo --device DEVICE_ID status --json`。在 `features` 中查找与目标分类对应的 `model_import_chat`、`model_import_decision`、`model_import_embedding` 或 `model_import_rerank`。例如，只有 `model_import_chat` 的旧构建支持导入对话模型，即使它能运行已经安装的重排模型。

| 分类及 CLI 类型 | 手动推送目录 | 支持的本地包 |
| --- | --- | --- |
| 对话 `chat` | `model-imports/` | 带 MNN 对话配置、分词器和所需权重的模型目录。多模态模型还需配套视觉文件。 |
| 决策 `decision` | `decision-models/` | 广场同规格的 Laya FP16 图和分词器（`laya.mnn`、`laya.tokbin`），或声明 `h2o-lightning-v1.4.2` 决策格式的完整 H2O-Lightning MNN 包。 |
| 向量 `embedding` | `embedding-models/` | 带 MNN 配置和配套分词器、能被识别为文本编码器的模型包，如广场的 BGE 和 GTE。单独的编码器图和外部分词器无法直接导入。 |
| 重排 `rerank` | `rerank-models/` | 已识别的 MNN 官方 Qwen3-Reranker 0.6B、4B 和 8B 模型包，按模型图指纹和配套权重大小校验。 |

类型决定用哪套加载和推理接口。目录名可以自定，App 会检查包内文件。导入成功后使用返回的模型 ID 加载。手动推送的目录要先传完整，再运行 `model scan --type TYPE`。

### 推送对话模型目录

已开启命令行控制时，`turbo --device DEVICE_ID model import 本地模型目录` 会完成推送和注册。已有完整目录在设备上时，可直接使用 `turbo --device DEVICE_ID model scan`。

在电脑准备适配当前 App 的完整 MNN 包。检查 `config.json`、`llm_config.json`、分词器、模型及其配置引用的权重。可按模型发布页核对版本、文件大小或哈希。原始 safetensors、GGUF 或单独一个 `.mnn` 文件无法作为完整模型包导入。

推送目录位于 App 沙箱，HDC 用 `-b com.torry.turbochat` 选择调试应用。若还没有 `model-imports/`，打开模型页的「模型管理」，点一次「扫描已推送目录」先创建它。执行命令时从**模型目录的父目录**进入，源参数使用实际文件夹名：

```sh
hdc -t DEVICE_ID file send -b com.torry.turbochat Qwen3-4B-Instruct-2507-MNN /data/storage/el2/base/haps/entry/files/model-imports/
```

传输完成后再次扫描。模型出现在对话列表后，选中并加载。重复扫描同一个目录不会添加副本。 [HDC 命令参考](https://developer.huawei.com/consumer/cn/doc/HarmonyOS-Guides/hdc/)

旧版本已经放在 `files/laya-probe/` 的 Laya 文件仍可从原条目加载。新导入使用决策分类。

## 调用 API

从 App 的「API 服务」页启动服务，或通过 CLI 执行 `turbo --device DEVICE_ID api start --local`。以实际配置端口为准，默认是 `8080`。开启鉴权时，将本机保存的 API Key 作为 `Authorization: Bearer ...` 传入。可以在服务启动后按需加载模型。先调用 `GET /v1/models` 并从返回值读取实际模型 ID，状态码 200 但列表为空表示当前没有已加载模型。

| 调用程序的位置 | OpenAI 兼容客户端的 Base URL |
| --- | --- |
| 与 Turbo 在同一台设备 | `http://127.0.0.1:8080/v1` |
| 与 Turbo 在同一局域网的电脑 | 使用 App 服务页显示的设备地址和端口，在末尾加 `/v1` |
| 通过 USB 连接断网设备的电脑 | 先做 HDC 正向转发，Base URL 为 `http://127.0.0.1:18080/v1` |

### 通过 USB 发送对话请求

用数据线连接电脑并开启设备的 USB 调试，在 App 内加载对话模型、启动 API 服务。下面在电脑上直接用 PowerShell 调用接口。

电脑上的 API 客户端访问 `http://127.0.0.1:18080/v1`。在 `fport` 命令中，第一个端口 `18080` 在电脑上。改用其他空闲端口时，客户端地址也要改成对应端口。第二个端口 `8080` 在鸿蒙设备上，必须与 Turbo「API 服务」页显示的端口一致。HDC 会沿 USB 转发请求，设备无需接入 Wi-Fi 或局域网。

同时转发两台设备时，分别指定设备 ID 和电脑端口，例如 `18080` 和 `18081`。两台设备自己的服务端口都可以是 `8080`。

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

可运行 `hdc fport ls` 检查转发规则。使用 Bash 时，也可以用以下命令检查连接。启用鉴权时，从本机环境读取 `TURBO_API_KEY`。未启用时省略 `-H` 和请求头。

```bash
hdc -t DEVICE_ID fport tcp:18080 tcp:8080
curl --noproxy 127.0.0.1 -f -H "Authorization: Bearer ${TURBO_API_KEY}" http://127.0.0.1:18080/v1/models
hdc -t DEVICE_ID fport rm tcp:18080 tcp:8080
```

### 可调用的接口

| 任务 | 接口 |
| --- | --- |
| 对话与图片问答 | `POST /v1/chat/completions` 或 `POST /v1/responses`。示例见 [README 的 API 服务说明](../README.md#openai-兼容-api-服务)。断网设备使用 Base64 图片数据 URI。 |
| 候选选择、评分或是非判断 | `POST /v1/decisions`。准备决策模型，字段见 [决策 API](../README.md#决策-api)。 |
| 文本向量 | `POST /v1/embeddings`。准备向量模型，见 [向量 API](../README.md#向量-api)。 |
| 相关度重排 | `POST /v1/rerank`。准备重排模型，见 [重排 API](rerank-api.md)。 |
| 运行状态 | `GET /turbo/runtime`。字段见 [运行状态 API](runtime-api.md)。 |

## 验收和排查

- **安装**。HDC 回报成功后检查包名和版本。签名不匹配时核对设备已有的签名身份、目标设备是否在调试 Profile 内。未得到授权前保留现有安装和数据。
- **模型推送后未出现**。核对分类、目标目录和传输结果，在对应分类的「模型管理」中扫描，或执行 `model scan --type TYPE --json` 查看具体错误。修正报错的文件后再次扫描。
- **服务已开却连不上**。确认目标设备、服务端口和 `hdc fport ls`。若电脑端口被占用，另选一个空闲的本地端口。电脑设置了代理时，应让回环地址直连。服务页没有局域网地址时仍可走 USB。设备后台能力受设备和系统限制，检查时让 Turbo 保持前台。
- **请求已连通但推理失败**。401 时核对 API Key。模型列表为空或缺少目标 ID 时，先在正确分类加载模型。用该路由的正确请求格式做一次小型真实推理，记录模型 ID、接口、HTTP 状态和是否返回有效结果。

### 完整流程示例

电脑可联网、平板只有 USB、且用户需要首次安装时，可先下载和校验 HAP，再签名安装。准备一个合适的对话模型，推送、扫描并加载。启动服务并转发端口后，用 `/v1/models` 确认模型 ID，再发送一个简单的对话请求。验收成功以返回有效回答为准。

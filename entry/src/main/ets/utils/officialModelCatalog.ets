import { BuiltinModelFileSpec, CatalogGenerationDefaults, ModelCatalogItem, ModelDownloadSource } from '../models/BuiltinModelDownloadTypes'
import { catalogCapabilityLabels, modelCatalogBrand } from './modelCatalog'
import { ModelFileSnapshot, inferSupportsImageFromLlmConfig, validateModelDirectorySnapshot } from './modelCompatibility'

interface OfficialModelSource {
  ModelScope?: string
  HuggingFace?: string
  Modelers?: string
}

interface OfficialModelEntry {
  modelName: string
  vendor?: string
  tags?: string[]
  sources: OfficialModelSource
  file_size: number
}

interface OfficialMarket {
  version: string
  models: OfficialModelEntry[]
  tagTranslations?: Record<string, string>
}

export interface OfficialCatalog {
  version: number
  items: ModelCatalogItem[]
  alternateSources: Record<string, ModelDownloadSource[]>
}

interface ModelScopeFile {
  Type: string
  Path: string
  Size: number
  Revision?: string
  Sha256?: string
}

interface ModelScopeCommit {
  Id?: string
  ShortId?: string
}

interface ModelScopeFilesData {
  Files: ModelScopeFile[]
  LatestCommitter: ModelScopeCommit
}

interface ModelScopeFilesResponse {
  Success: boolean
  Data: ModelScopeFilesData
}

export interface OfficialRepoFiles {
  revision: string
  files: BuiltinModelFileSpec[]
}

const MODEL_SCOPE_ROOT: string = 'https://modelscope.cn/models/'
const REPO_PATTERN: RegExp = /^MNN\/[A-Za-z0-9_.-]+$/
const DOWNLOAD_REPO_PATTERN: RegExp = /^[A-Za-z0-9_-]+\/[A-Za-z0-9_.-]+$/
const COMMIT_PATTERN: RegExp = /^[a-f0-9]{8,64}$/

// These exports previously failed generation in this app; retain other official models.
const EXCLUDED_REPOS: string[] = ['mnn/qwen1.5-1.8b-chat-mnn', 'mnn/hunyuan-0.5b-instruct-mnn']

interface UnavailableModelPackage {
  repo: string
  revision: string
  reason: string
}

// Match the audited package revision only, so an upstream replacement can be checked normally.
const UNAVAILABLE_PACKAGES: UnavailableModelPackage[] = [
  { repo: 'MNN/chatglm2-6b-MNN', revision: 'a0bfce87f7f40a78293410d6baedfb249771dfc0',
    reason: '该版本模型包的分词器前缀超出词表范围，暂不下载。请等待模型包更新，或选择其他模型。' },
  { repo: 'MNN/chatglm3-6b-MNN', revision: '120597759ccd0b76135b1c14e0cf10ddfcbc0357',
    reason: '该版本模型包的分词器前缀超出词表范围，暂不下载。请等待模型包更新，或选择其他模型。' },
  { repo: 'MNN/gemma-7b-it-MNN', revision: '05af3cf87a2ca81e6c5d5425a49026b0b90f6a17',
    reason: '该版本模型包缺少完整对话模板和轮次停止配置，暂不下载。请使用更新的完整模型包。' }
]

function translatedTag(translations: Record<string, string> | undefined, key: string, fallback: string): string {
  const value = translations?.[key]
  return typeof value === 'string' && value.trim().length > 0 ? value : fallback
}

export function parseOfficialModelCatalog(text: string, existing: ModelCatalogItem[]): OfficialCatalog {
  const parsed = JSON.parse(text) as OfficialMarket
  const version = Number(parsed.version)
  if ((typeof parsed.version !== 'string' && typeof parsed.version !== 'number') || !Number.isSafeInteger(version) || version < 1 || !Array.isArray(parsed.models) || parsed.models.length === 0) {
    throw new Error('MNN 官方模型目录格式无效')
  }
  let validEntries = 0
  const items: ModelCatalogItem[] = []
  const alternateSources: Record<string, ModelDownloadSource[]> = {}
  const knownSources = existing.map((item: ModelCatalogItem) => item.sourceUrl.toLowerCase())
  const directories = existing.map((item: ModelCatalogItem) => item.directoryName.toLowerCase())
  for (const entry of parsed.models) {
    const repo = entry?.sources?.ModelScope ?? ''
    if (!REPO_PATTERN.test(repo) || !Number.isSafeInteger(entry.file_size) || entry.file_size <= 0) continue
    validEntries++
    if (EXCLUDED_REPOS.includes(repo.toLowerCase())) continue
    const directoryName = repo.split('/')[1]
    if (directoryName === '.' || directoryName === '..') continue
    const sourceUrl = `${MODEL_SCOPE_ROOT}${repo}`
    const tags: string[] = Array.isArray(entry.tags) ? entry.tags.filter((tag: string) => typeof tag === 'string') : []
    const embedding = tags.includes('Embedding') || /^(?:bge|gte)[-_]/i.test(directoryName) || /embedding/i.test(directoryName)
    if (tags.includes('ImageGen') || tags.includes('AudioGen') || tags.includes('NPU') ||
      tags.includes('Rerank') || tags.includes('Safety') || /rerank/i.test(directoryName) ||
      (tags.includes('Audio') && !tags.includes('Vision')) || (tags.includes('Video') && !tags.includes('Vision')) ||
      /^(?:mobilellm-\d+(?:\.\d+)?[mb]|codegeex2-\d+(?:\.\d+)?b)-mnn$/i.test(directoryName) ||
      (!embedding && /(?:rerank|guard|omni|diffusion|qnn|eagle|dflash|(?:^|-)base(?:-|$))/i.test(directoryName))) continue
    const sources: ModelDownloadSource[] = []
    const huggingFace = entry.sources.HuggingFace ?? ''
    const modelers = entry.sources.Modelers ?? ''
    if (validDownloadRepo(huggingFace)) sources.push({ name: 'Hugging Face', url: `https://huggingface.co/${huggingFace}` })
    if (validDownloadRepo(modelers)) sources.push({ name: '魔乐', url: `https://modelers.cn/models/${modelers}` })
    if (sources.length > 0) alternateSources[sourceUrl.toLowerCase()] = sources
    if (knownSources.includes(sourceUrl.toLowerCase()) || directories.includes(directoryName.toLowerCase())) continue
    const displayName = directoryName.replace(/-mnn$/i, '')
    const id = `official-${directoryName.toLowerCase()}`
    if (existing.some((item: ModelCatalogItem) => item.id === id)) continue
    const supportsImage = tags.includes('Vision')
    const translations = parsed.tagTranslations
    const capabilities: string[] = [embedding ? '向量' : translatedTag(translations, 'Chat', '对话')]
    if (supportsImage) capabilities.push(translatedTag(translations, 'Vision', '图像理解'))
    if (tags.includes('Think')) capabilities.push(translatedTag(translations, 'Think', '深度思考'))
    if (tags.includes('Code')) capabilities.push(translatedTag(translations, 'Code', '代码'))
    if (tags.includes('Math')) capabilities.push(translatedTag(translations, 'Math', '数学'))
    items.push({
      id, modelId: id, modelType: embedding ? 'embedding' : 'chat', directoryName, displayName, shortName: displayName,
      description: embedding ? '将文本转换为向量，用于语义检索和相似度计算。' : supportsImage ? '支持文本与图片输入的多模态对话模型。' : '文本对话模型。',
      provider: modelCatalogBrand(displayName, typeof entry.vendor === 'string' ? entry.vendor : ''),
      sourceName: 'ModelScope', sourceUrl, supportsImage, capabilities, recommended: false,
      files: [], totalBytes: entry.file_size
    })
    knownSources.push(sourceUrl.toLowerCase())
    directories.push(directoryName.toLowerCase())
  }
  if (validEntries === 0) throw new Error('官方目录没有有效的模型条目')
  return { version, items, alternateSources }
}

export function officialModelRepo(item: ModelCatalogItem): string {
  const repo = item.sourceUrl.startsWith(MODEL_SCOPE_ROOT) ? item.sourceUrl.substring(MODEL_SCOPE_ROOT.length) : ''
  if (!validDownloadRepo(repo)) {
    throw new Error('模型的魔搭仓库地址无效')
  }
  return repo
}

export function validDownloadRepo(repo: string): boolean {
  return typeof repo === 'string' && DOWNLOAD_REPO_PATTERN.test(repo) &&
    !repo.split('/').some((part: string) => part === '.' || part === '..')
}

export function isModelPackageFile(path: string): boolean {
  if (!safePath(path)) return false
  const name = path.split('/').pop() ?? ''
  return /^(?:config\.json|llm_config\.json|merges\.txt|vocab\.json|sentencepiece\.bpe\.model|tokenizer.*)$/.test(name) ||
    /\.(?:mnn|mnn\.weight|bin|mtok)$/.test(name)
}

function safePath(path: string): boolean {
  return typeof path === 'string' && /^[A-Za-z0-9._/-]+$/.test(path) &&
    path.split('/').every((part: string) => part.length > 0 && part !== '.' && part !== '..')
}

export function parseOfficialRepoFiles(text: string, repo: string): OfficialRepoFiles {
  if (!validDownloadRepo(repo)) {
    throw new Error('模型仓库名称无效')
  }
  const response = JSON.parse(text) as ModelScopeFilesResponse
  const data = response.Data
  if (response.Success !== true || !Array.isArray(data?.Files)) throw new Error('无法读取魔搭模型文件清单')
  let revision = (data.LatestCommitter?.Id || data.LatestCommitter?.ShortId || '').toLowerCase()
  if (!COMMIT_PATTERN.test(revision)) throw new Error('魔搭未返回有效的模型提交版本')
  const commits: string[] = []
  for (const file of data.Files) {
    if (file.Type === 'blob' && typeof file.Revision === 'string' &&
      COMMIT_PATTERN.test(file.Revision.toLowerCase()) && file.Revision.toLowerCase().startsWith(revision) &&
      !commits.includes(file.Revision.toLowerCase())) commits.push(file.Revision.toLowerCase())
  }
  if (commits.length === 1) revision = commits[0]
  const files: BuiltinModelFileSpec[] = []
  for (const file of data.Files) {
    if (file.Type !== 'blob' || typeof file.Path !== 'string') continue
    if (!isModelPackageFile(file.Path.split('/').pop() ?? '')) continue
    if (!safePath(file.Path) || !Number.isSafeInteger(file.Size) || file.Size <= 0 ||
      files.some((item: BuiltinModelFileSpec) => item.relativePath === file.Path)) {
      throw new Error('魔搭模型文件路径或大小无效')
    }
    const item: BuiltinModelFileSpec = { relativePath: file.Path, sizeBytes: file.Size,
      url: `${MODEL_SCOPE_ROOT}${repo}/resolve/${revision}/${file.Path}` }
    if (file.Sha256 !== undefined) {
      if (!/^[a-f0-9]{64}$/i.test(file.Sha256)) throw new Error('魔搭模型文件校验值无效')
      item.sha256 = file.Sha256.toLowerCase()
    }
    files.push(item)
  }
  if (!files.some((file: BuiltinModelFileSpec) => file.relativePath === 'config.json') ||
    !files.some((file: BuiltinModelFileSpec) => file.relativePath === 'llm_config.json')) {
    throw new Error('模型仓库缺少 config.json 或 llm_config.json')
  }
  files.sort((a: BuiltinModelFileSpec, b: BuiltinModelFileSpec) => a.relativePath.localeCompare(b.relativePath))
  return { revision, files }
}

interface HuggingFaceRevision {
  sha: string
}

interface HuggingFaceFile {
  type: string
  path: string
  size: number
  lfs?: HuggingFaceLfs
}

interface HuggingFaceLfs {
  oid?: string
  size?: number
}

interface ModelersFile {
  type: string
  path: string
  size: number
  etag?: string
}

interface ModelersCommit {
  commit_sha?: string
}

interface ModelersLastCommit {
  commit?: ModelersCommit
}

interface ModelersTree {
  tree?: ModelersFile[]
  last_commit?: ModelersLastCommit
}

interface ModelersResponse {
  data?: ModelersTree
}

type CatalogRead = (url: string) => Promise<string>

export async function resolveAlternateRepoFiles(sourceUrl: string, read: CatalogRead): Promise<OfficialRepoFiles> {
  const huggingFace = sourceUrl.startsWith('https://huggingface.co/')
  const prefix = huggingFace ? 'https://huggingface.co/' : 'https://modelers.cn/models/'
  const repo = sourceUrl.startsWith(prefix) ? sourceUrl.substring(prefix.length) : ''
  if (!validDownloadRepo(repo)) throw new Error('模型仓库地址无效')
  const files: BuiltinModelFileSpec[] = []
  let revision: string
  if (huggingFace) {
    const api = `https://huggingface.co/api/models/${repo}`
    const metadata = JSON.parse(await read(api)) as HuggingFaceRevision
    revision = checkedAlternateRevision(metadata.sha)
    const tree = JSON.parse(await read(`${api}/tree/${revision}?recursive=true`)) as HuggingFaceFile[]
    if (!Array.isArray(tree)) throw new Error('Hugging Face 文件清单无效')
    for (const file of tree) {
      if (file.type !== 'file') continue
      addAlternateFile(files, file.path, file.lfs?.size ?? file.size, file.lfs?.oid,
        `${sourceUrl}/resolve/${revision}`)
    }
  } else {
    const api = `https://modelers.cn/api/v1/file/${repo}?path=`
    const data = (JSON.parse(await read(api)) as ModelersResponse).data
    revision = checkedAlternateRevision(data?.last_commit?.commit?.commit_sha)
    const root = `https://modelers.cn/coderepo/web/v1/file/${repo}/${revision}/media`
    await collectModelersFiles(data?.tree, api, root, '', files, read)
  }
  if (!files.some((file: BuiltinModelFileSpec) => file.relativePath === 'config.json') ||
    !files.some((file: BuiltinModelFileSpec) => file.relativePath === 'llm_config.json')) {
    throw new Error('模型仓库缺少 config.json 或 llm_config.json')
  }
  files.sort((a: BuiltinModelFileSpec, b: BuiltinModelFileSpec) => a.relativePath.localeCompare(b.relativePath))
  return { revision, files }
}

function checkedAlternateRevision(revision?: string): string {
  if (typeof revision !== 'string' || !/^[a-f0-9]{40}$/i.test(revision)) {
    throw new Error('模型仓库未返回有效的提交版本')
  }
  return revision
}

function addAlternateFile(files: BuiltinModelFileSpec[], path: string, size: number, hash: string | undefined,
  root: string): void {
  if (typeof path !== 'string' || !isModelPackageFile(path.split('/').pop() ?? '')) return
  if (!safePath(path) || !Number.isSafeInteger(size) || size <= 0 ||
    files.some((file: BuiltinModelFileSpec) => file.relativePath === path)) {
    throw new Error('模型仓库文件路径或大小无效')
  }
  const digest = typeof hash === 'string' ? hash.replace(/^sha256:/i, '') : ''
  files.push({ relativePath: path, sizeBytes: size, url: `${root}/${path}`,
    sha256: /^[a-f0-9]{64}$/i.test(digest) ? digest.toLowerCase() : undefined })
}

async function collectModelersFiles(tree: ModelersFile[] | undefined, api: string, root: string,
  directory: string, files: BuiltinModelFileSpec[], read: CatalogRead): Promise<void> {
  if (!Array.isArray(tree)) throw new Error('魔乐文件清单无效')
  const prefix = directory.length > 0 ? `${directory}/` : ''
  for (const file of tree) {
    if (!safePath(file.path) || !file.path.startsWith(prefix) || file.path.substring(prefix.length).includes('/')) continue
    if (file.type === 'file') {
      addAlternateFile(files, file.path, file.size, file.etag, root)
    } else if (file.type === 'dir' && file.path.split('/').length <= 5) {
      const child = JSON.parse(await read(`${api}${encodeURIComponent(file.path)}`)) as ModelersResponse
      await collectModelersFiles(child.data?.tree, api, root, file.path, files, read)
    }
  }
}

export function resolveOfficialCatalogItem(
  item: ModelCatalogItem, files: BuiltinModelFileSpec[], configText: string, llmConfigText: string
): ModelCatalogItem {
  const unavailable = officialPackageCompatibilityMessage(item, files)
  if (unavailable.length > 0) throw new Error(unavailable)
  const supportsImage = inferSupportsImageFromLlmConfig(llmConfigText)
  const snapshots: ModelFileSnapshot[] = files.map((file: BuiltinModelFileSpec): ModelFileSnapshot => {
    return { relativePath: file.relativePath, sizeBytes: file.sizeBytes }
  })
  const result = validateModelDirectorySnapshot({ configText, llmConfigText, files: snapshots,
    expectedFiles: [], supportsImage, requireChatTemplate: item.modelType !== 'rerank' && item.modelType !== 'embedding', isEmbedding: item.modelType === 'embedding' })
  if (!result.compatible) throw new Error(`模型目录预检失败：${result.message}`)
  const config = JSON.parse(configText) as Record<string, Object>
  const defaults: CatalogGenerationDefaults = {}
  if (typeof config['temperature'] === 'number' && Number.isFinite(config['temperature']) &&
    (config['temperature'] as number) > 0) defaults.temperature = config['temperature'] as number
  if (config['top_p'] === undefined) config['top_p'] = config['topP']
  if (config['top_k'] === undefined) config['top_k'] = config['topK']
  if (config['repetition_penalty'] === undefined) config['repetition_penalty'] = config['penalty']
  if (typeof config['top_p'] === 'number' && Number.isFinite(config['top_p']) &&
    (config['top_p'] as number) > 0 && (config['top_p'] as number) <= 1) defaults.topP = config['top_p'] as number
  if (typeof config['top_k'] === 'number' && Number.isInteger(config['top_k']) &&
    (config['top_k'] as number) > 0) defaults.topK = config['top_k'] as number
  if (typeof config['repetition_penalty'] === 'number' && Number.isFinite(config['repetition_penalty']) &&
    (config['repetition_penalty'] as number) > 0) defaults.repetitionPenalty = config['repetition_penalty'] as number
  let totalBytes = 0
  files.forEach((file: BuiltinModelFileSpec) => { totalBytes += file.sizeBytes })
  return { id: item.id, modelId: item.modelId, modelType: item.modelType, directoryName: item.directoryName,
    variantGroup: item.variantGroup, variantLabel: item.variantLabel, displayName: item.displayName, shortName: item.shortName, description: item.description,
    provider: item.provider, sourceName: item.sourceName, sourceUrl: item.sourceUrl,
    recommended: item.recommended, minAppVersionCode: item.minAppVersionCode, files, totalBytes, supportsImage,
    capabilities: item.modelType === 'embedding' ? ['向量'] : supportsImage ? ['对话', '图像理解', ...catalogCapabilityLabels(item.capabilities).filter((value: string) => value !== '对话' && value !== '图像理解')] :
      catalogCapabilityLabels(item.capabilities).filter((value: string) => value !== '图像理解'),
    runtime: item.modelType === 'rerank' || item.modelType === 'embedding' ? undefined : item.runtime ??
      { systemPrompt: '你是一个有帮助的助手。请使用简体中文回答。', contextMessageLimit: 6, generationDefaults: defaults } }
}

export function officialPackageCompatibilityMessage(item: ModelCatalogItem, files: BuiltinModelFileSpec[]): string {
  const unavailable = UNAVAILABLE_PACKAGES.find((pkg: UnavailableModelPackage) =>
    item.sourceUrl === `${MODEL_SCOPE_ROOT}${pkg.repo}` && files.some((file: BuiltinModelFileSpec) =>
      file.url.startsWith(`${MODEL_SCOPE_ROOT}${pkg.repo}/resolve/${pkg.revision}/`)))
  return unavailable?.reason ?? ''
}

interface OfficialRerankerEntry {
  Name: string
  Path: string
  StorageSize: number
  IsAccessible?: number
  IsPublished?: number
}

interface OfficialRerankerData {
  Models: OfficialRerankerEntry[]
  TotalCount: number
}

interface OfficialRerankerResponse {
  Data: OfficialRerankerData
}

export function parseOfficialRerankerCatalog(text: string): ModelCatalogItem[] {
  const response = JSON.parse(text) as OfficialRerankerResponse
  const data = response.Data
  if (!Array.isArray(data?.Models) || !Number.isSafeInteger(data.TotalCount) ||
    data.TotalCount < 0 || data.TotalCount > data.Models.length) throw new Error('重排模型目录格式无效或不完整')
  const items: ModelCatalogItem[] = []
  for (const model of data.Models) {
    if (model?.Path !== 'MNN' || typeof model.Name !== 'string' ||
      !/^Qwen3-Reranker-[A-Za-z0-9._-]+$/.test(model.Name) || model.Name.includes('..') ||
      model.IsAccessible === 0 || model.IsPublished === 0 ||
      !Number.isSafeInteger(model.StorageSize) || model.StorageSize <= 0) continue
    const id = `official-${model.Name.toLowerCase()}`
    if (items.some((item: ModelCatalogItem) => item.id === id)) continue
    const name = model.Name.replace(/-mnn$/i, '')
    items.push({ id, modelId: id, modelType: 'rerank', directoryName: model.Name,
      displayName: name, shortName: name, description: '对查询与候选文本的相关性评分并排序。',
      provider: 'Qwen', sourceName: 'ModelScope', sourceUrl: `${MODEL_SCOPE_ROOT}MNN/${model.Name}`,
      supportsImage: false, capabilities: [], recommended: false, files: [], totalBytes: model.StorageSize })
  }
  items.sort((a: ModelCatalogItem, b: ModelCatalogItem) => a.totalBytes - b.totalBytes)
  return items
}

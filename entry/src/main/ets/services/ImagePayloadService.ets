import util from '@ohos.util'
import { hilog } from '@kit.PerformanceAnalysisKit'
import photoAccessHelper from '@ohos.file.photoAccessHelper'
import fs from '@ohos.file.fs'
import image from '@ohos.multimedia.image'
import { API_IMAGE_MAX_BYTES } from './ApiImageDownload'
import { ImagePayload, VISION_MAX_PIXELS, VISION_MAX_REQUEST_PIXELS } from '../models/ChatTypes'

export class ImagePayloadService {
  async pickImage(): Promise<string | undefined> {
    return (await this.pickImages(1))[0]
  }

  async pickImages(maxCount: number): Promise<string[]> {
    const photoPicker = new photoAccessHelper.PhotoViewPicker()
    const options = new photoAccessHelper.PhotoSelectOptions()
    options.MIMEType = photoAccessHelper.PhotoViewMIMETypes.IMAGE_TYPE
    options.maxSelectNumber = maxCount
    try {
      const result = await photoPicker.select(options)
      return result.photoUris
    } catch (_) {
      return []
    }
  }

  async buildChatImages(uris: string[], resolveUri: (uri: string) => Promise<string>,
    isCancelled: () => boolean): Promise<ImagePayload[]> {
    const images: ImagePayload[] = []
    let pixels = 0
    for (const uri of uris) {
      if (isCancelled()) break
      const source = await resolveUri(uri)
      if (isCancelled()) break
      const image = await this.buildImagePayload(source)
      pixels += image.width * image.height
      if (pixels > VISION_MAX_REQUEST_PIXELS) {
        const error = new Error('本次图片的总像素过多，请减少图片或缩小尺寸')
        error.name = 'InvalidImageError'
        throw error
      }
      images.push(image)
    }
    return images
  }

  async buildImagePayload(uri: string): Promise<ImagePayload> {
    let file: fs.File | undefined = undefined
    let source: image.ImageSource | undefined = undefined
    let pixelMap: image.PixelMap | undefined = undefined
    try {
      if (uri.startsWith('data:image/')) {
        if (uri.length > Math.ceil(API_IMAGE_MAX_BYTES / 3) * 4 + 64) throw new Error('图片文件过大')
        const separator = uri.indexOf(',')
        const bytes = new util.Base64Helper().decodeSync(uri.substring(separator + 1))
        source = image.createImageSource(bytes.buffer)
      } else {
        file = fs.openSync(uri, fs.OpenMode.READ_ONLY)
        source = image.createImageSource(file.fd)
      }
      const sourceInfo = await source.getImageInfo()
      const sourceWidth = sourceInfo.size.width
      const sourceHeight = sourceInfo.size.height
      const sourcePixels = sourceWidth * sourceHeight
      if (uri.startsWith('data:image/') && (!['image/png', 'image/jpeg', 'image/webp'].includes(sourceInfo.mimeType) ||
        sourceWidth <= 0 || sourceHeight <= 0 || sourcePixels > 40000000)) {
        throw new Error('图片格式或尺寸不受支持')
      }
      const scale = sourcePixels > VISION_MAX_PIXELS ? Math.sqrt(VISION_MAX_PIXELS / sourcePixels) : 1
      const targetWidth = Math.max(1, Math.round(sourceWidth * scale))
      const targetHeight = Math.max(1, Math.round(sourceHeight * scale))

      pixelMap = await source.createPixelMap({
        desiredPixelFormat: image.PixelMapFormat.RGBA_8888,
        desiredSize: {
          width: targetWidth,
          height: targetHeight
        }
      })
      if (!pixelMap) {
        pixelMap = await source.createPixelMap({
          desiredPixelFormat: image.PixelMapFormat.RGBA_8888
        })
      }
      if (!pixelMap) {
        throw new Error('createPixelMap returned undefined')
      }
      const info = await pixelMap.getImageInfo()
      const width = info.size.width
      const height = info.size.height
      const pixels = new ArrayBuffer(width * height * 4)
      await pixelMap.readPixelsToBuffer(pixels)
      return { pixels, width, height }
    } catch (err) {
      hilog.error(0x0000, 'TurboAIChat', 'Image decoding failed: %{public}s', JSON.stringify(err))
      const error = new Error(uri.startsWith('data:image/') ? 'image 无法解码，请提供有效的图片数据。' :
        '图片读取失败，请重新选择图片后重试。')
      error.name = 'InvalidImageError'
      throw error
    } finally {
      if (pixelMap) {
        await pixelMap.release()
      }
      if (source) {
        source.release()
      }
      if (file) {
        try {
          fs.closeSync(file)
        } catch (_) {
        }
      }
    }
  }
}

import { common } from '@kit.AbilityKit'
import { fileIo, fileUri } from '@kit.CoreFileKit'
import { uniformTypeDescriptor } from '@kit.ArkData'
import { image } from '@kit.ImageKit'
import { photoAccessHelper } from '@kit.MediaLibraryKit'
import { systemShare } from '@kit.ShareKit'
import { CHAT_SHARE_MAX_PIXELS, CHAT_SHARE_OUTER_INSET, CHAT_SHARE_PANEL_WIDTH } from '../utils/chatShare'

const SHARE_PREFIX = 'chat-share-'
const SHARE_LIFETIME = 24 * 60 * 60 * 1000

export async function writeChatShareImage(context: common.UIAbilityContext, pixels: image.PixelMap): Promise<string> {
  try {
    for (const name of fileIo.listFileSync(context.cacheDir)) {
      if (!name.startsWith(SHARE_PREFIX) || !name.endsWith('.png')) continue
      const path = context.cacheDir + '/' + name
      if (Date.now() - fileIo.statSync(path).mtime * 1000 > SHARE_LIFETIME) fileIo.unlinkSync(path)
    }
  } catch (_) {}
  const path = context.cacheDir + '/' + SHARE_PREFIX + Date.now() + '-' + Math.floor(Math.random() * 1000000) + '.png'
  const file = fileIo.openSync(path, fileIo.OpenMode.CREATE | fileIo.OpenMode.WRITE_ONLY)
  const packer = image.createImagePacker()
  try {
    await packer.packToFile(pixels, file.fd, { format: 'image/png', quality: 100 })
  } finally {
    fileIo.closeSync(file)
    await packer.release()
  }
  return path
}

export async function saveChatShareImage(context: common.UIAbilityContext, path: string): Promise<boolean> {
  const helper = photoAccessHelper.getPhotoAccessHelper(context)
  const destinations = await helper.showAssetsCreationDialog([fileUri.getUriFromPath(path)],
    [{ title: '问答分享', fileNameExtension: 'png', photoType: photoAccessHelper.PhotoType.IMAGE }])
  if (destinations.length === 0) return false
  const source = fileIo.openSync(path, fileIo.OpenMode.READ_ONLY)
  try {
    const target = fileIo.openSync(destinations[0], fileIo.OpenMode.WRITE_ONLY)
    try {
      await fileIo.copyFile(source.fd, target.fd)
    } finally {
      fileIo.closeSync(target)
    }
  } finally {
    fileIo.closeSync(source)
  }
  return true
}

export async function shareChatShareImage(context: common.UIAbilityContext, path: string): Promise<void> {
  const data = new systemShare.SharedData({
    utd: uniformTypeDescriptor.UniformDataType.PNG, uri: fileUri.getUriFromPath(path)
  })
  await new systemShare.ShareController(data).show(context, {
    previewMode: systemShare.SharePreviewMode.DETAIL, selectionMode: systemShare.SelectionMode.SINGLE
  })
}

export async function joinChatSharePixels(parts: image.PixelMap[], dark: boolean, panelWidth: number = CHAT_SHARE_PANEL_WIDTH): Promise<image.PixelMap> {
  const info = await Promise.all(parts.map((part: image.PixelMap) => part.getImageInfo()))
  const cardWidth = info[0].size.width
  const format = info[0].pixelFormat
  // Every internal edge has layout padding. Drop the antialiased snapshot boundary rows.
  const edgeRows = 2
  const cardHeight = info.reduce((total: number, item: image.ImageInfo) => total + item.size.height, 0) -
    (parts.length - 1) * edgeRows * 2
  const margin = Math.round(CHAT_SHARE_OUTER_INSET * cardWidth / panelWidth)
  const radius = Math.min(margin, Math.floor(cardWidth / 2), Math.floor(cardHeight / 2))
  const width = cardWidth + 2 * margin
  const height = cardHeight + 2 * margin
  if (width * height > CHAT_SHARE_MAX_PIXELS) throw new Error('Share image exceeds supported dimensions')
  const rowSize = width * 4
  const output = new Uint8Array(rowSize * height)
  const red = dark ? 9 : 222
  const green = dark ? 18 : 230
  const blue = dark ? 29 : 239
  const bg = format === image.PixelMapFormat.BGRA_8888 ? [blue, green, red, 255] : [red, green, blue, 255]
  const backgroundRow = new Uint8Array(rowSize)
  for (let x = 0; x < rowSize; x += 4) backgroundRow.set(bg, x)
  for (let row = 0; row < height; row++) output.set(backgroundRow, row * rowSize)
  // Round only the complete card so the stitched sections share one continuous frame.
  let cardRow = 0
  for (let index = 0; index < parts.length; index++) {
    const part = parts[index]
    const current = info[index]
    if (current.size.width !== cardWidth || current.pixelFormat !== format ||
      (format !== image.PixelMapFormat.RGBA_8888 && format !== image.PixelMapFormat.BGRA_8888)) {
      throw new Error('Share image geometry changed during rendering')
    }
    const stride = part.getBytesNumberPerRow()
    const bytes = new Uint8Array(stride * current.size.height)
    await part.readPixelsToBuffer(bytes.buffer)
    const start = index === 0 ? 0 : edgeRows
    const end = index === parts.length - 1 ? current.size.height : current.size.height - edgeRows
    for (let row = start; row < end; row++) {
      const distance = Math.min(cardRow, cardHeight - 1 - cardRow) + 0.5
      const cut = distance < radius ? Math.round(radius - Math.sqrt(radius * radius - (radius - distance) ** 2)) : 0
      const startByte = (margin + cardRow) * rowSize + (margin + cut) * 4
      output.set(bytes.subarray(stride * row + cut * 4, stride * row + (cardWidth - cut) * 4), startByte)
      // Fractional VP widths can leave a transparent boundary column in native snapshots.
      // Composite those edge pixels onto the card rather than exporting a black hairline.
      const card = format === image.PixelMapFormat.BGRA_8888 ?
        (dark ? [50, 34, 20] : [253, 253, 253]) : (dark ? [20, 34, 50] : [253, 253, 253])
      for (const x of [cut, cut + 1, cardWidth - cut - 2, cardWidth - cut - 1]) {
        const offset = (margin + cardRow) * rowSize + (margin + x) * 4
        const alpha = output[offset + 3] / 255
        if (alpha >= 1) continue
        for (let channel = 0; channel < 3; channel++) {
          output[offset + channel] = Math.min(255, output[offset + channel] + card[channel] * (1 - alpha))
        }
        output[offset + 3] = 255
      }
      cardRow++
    }
  }
  return image.createPixelMap(output.buffer, { size: { width, height }, srcPixelFormat: format, pixelFormat: format })
}

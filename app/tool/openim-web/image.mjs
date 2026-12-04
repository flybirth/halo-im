const extensions = new Map([
  ['image/jpeg', 'jpg'], ['image/png', 'png'], ['image/gif', 'gif'],
  ['image/webp', 'webp'], ['image/bmp', 'bmp'], ['image/avif', 'avif'],
])

export async function prepareImage(path) {
  try {
    const address = new URL(path)
    if (address.protocol !== 'blob:' || address.origin !== location.origin) {
      throw { errCode: 'web_im_image_invalid' }
    }
    const blob = await (await fetch(address)).blob()
    if (!blob.size || blob.size > 90 * 1024 * 1024 || blob.type === 'image/svg+xml') {
      throw { errCode: 'web_im_image_invalid' }
    }
    const bitmap = await createImageBitmap(blob)
    try {
      let { width, height } = bitmap
      let encoded = blob
      const scale = Math.min(1, 1920 / Math.max(width, height))
      const supported = extensions.has(blob.type)
      if (!supported || (blob.size > 400 * 1024 && ['image/jpeg', 'image/png'].includes(blob.type))) {
        const canvas = document.createElement('canvas')
        canvas.width = Math.max(1, Math.round(width * scale))
        canvas.height = Math.max(1, Math.round(height * scale))
        canvas.getContext('2d').drawImage(bitmap, 0, 0, canvas.width, canvas.height)
        const type = blob.type === 'image/jpeg' ? blob.type : 'image/png'
        const compressed = await new Promise(resolve => canvas.toBlob(resolve, type, 0.84))
        if (compressed && (!supported || compressed.size < blob.size)) {
          encoded = compressed
          width = canvas.width
          height = canvas.height
        }
      }
      const type = extensions.get(encoded.type)
      if (!type) throw { errCode: 'web_im_image_invalid' }
      const uuid = crypto.randomUUID()
      const file = new File([encoded], `${uuid}.${type}`, { type: encoded.type })
      const preview = URL.createObjectURL(file)
      return {
        file, preview,
        picture: { uuid, type, size: file.size, width, height, url: preview },
      }
    } finally {
      bitmap.close()
    }
  } catch (_) {
    throw { errCode: 'web_im_image_invalid' }
  } finally {
    if (typeof path === 'string' && path.startsWith('blob:')) URL.revokeObjectURL(path)
  }
}

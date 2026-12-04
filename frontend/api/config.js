import { get } from './request.js'
import { setAppConfig } from '../utils/storage.js'

export async function loadAppConfig(options = { silent: true }) {
  const response = await get('/front/api/app_config', {}, options)
  const config = response?.data || {}
  setAppConfig(config)
  return config
}

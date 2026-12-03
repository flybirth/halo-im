import { get } from './request.js'

export async function getDiscoverApps(options = {}) {
  const response = await get('/front/api/discover/apps', {}, options)
  return Array.isArray(response?.data) ? response.data : []
}

export async function getDiscoverAds(options = {}) {
  const response = await get('/front/api/discover/ads', {}, options)
  return Array.isArray(response?.data) ? response.data.slice(0, 3) : []
}

export async function getDiscoverNews(options = {}) {
  const response = await get('/front/api/discover/news', {}, options)
  return Array.isArray(response?.data) ? response.data : []
}

import { get, post } from './request.js'

export function addFavorite(data) {
  return post('/front/api/favorite/add', data)
}

export function getFavoriteList(params = {}) {
  return get('/front/api/favorite/list', params)
}

export function deleteFavorite(id) {
  return post('/front/api/favorite/delete', { id })
}

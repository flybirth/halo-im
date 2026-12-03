import config from '../../config/index.js'
import {getIMUserID,getAuthSessionID,getBusinessToken} from '../../utils/storage.js'
import {createDesktopBusinessClient} from './desktopBusiness.js'

export function createDesktopMediaBusiness(current = () => true) {
  return createDesktopBusinessClient({
    getIdentity: () => current() && getIMUserID() ? `${getIMUserID()}|${getAuthSessionID()}` : '',
    getToken: getBusinessToken,
    initialize: () => config.initializeRuntimeOrigin(),
    getOrigin: () => config.getBusinessUrl(),
  })
}

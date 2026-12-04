// Platform-only facade helpers are inventoried, never excluded from hashing.
// They do not create new mobile business features or HTTP contract changes.
export const desktopOnlyPages = Object.freeze(['pages/desktop/index'])
export const h5OnlyHelpers = Object.freeze([
  'getConversationHistoryClearBoundary',
  'getConversationHistoryClearedIDs',
])

export function classifyLegacyClientOperations(snapshot) {
  for (const page of desktopOnlyPages) {
    if (snapshot.pages.filter(value => value.path === page).length !== 1) {
      throw new Error(`Reviewed desktop entry missing or duplicated: ${page}`)
    }
  }
  for (const operation of h5OnlyHelpers) {
    if (snapshot.sdkOperations.filter(value => value === operation).length !== 1) {
      throw new Error(`Reviewed H5 cache helper missing or duplicated: ${operation}`)
    }
  }
  return {
    mobilePages: snapshot.pages.filter(page => !desktopOnlyPages.includes(page.path)),
    desktopPages: snapshot.pages.filter(page => desktopOnlyPages.includes(page.path)),
    sharedFacade: snapshot.sdkOperations.filter(operation => !h5OnlyHelpers.includes(operation)),
    h5CacheHelpers: snapshot.sdkOperations.filter(operation => h5OnlyHelpers.includes(operation)),
  }
}

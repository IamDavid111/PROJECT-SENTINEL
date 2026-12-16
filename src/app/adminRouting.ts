export type AdminRoute =
  | { page: 'companies' }
  | { page: 'company'; organizationId: string }
  | { page: 'anonymous-report'; organizationId: string; incidentId: string }
  | { page: 'admins' }

function adminPath(hash: string) {
  return hash.replace(/^#\/?/, '').split('?')[0]
}

export function isAdminHash(hash: string) {
  const path = adminPath(hash)
  return path === 'admin' || path.startsWith('admin/')
}

export function parseAdminRoute(hash: string): AdminRoute {
  const segments = adminPath(hash).split('/').filter(Boolean)
  if (segments[0] !== 'admin') return { page: 'companies' }
  if (segments[1] === 'admins') return { page: 'admins' }
  if (segments[1] === 'companies' && segments[2]) {
    if (segments[3] === 'anonymous' && segments[4]) {
      return { page: 'anonymous-report', organizationId: segments[2], incidentId: segments[4] }
    }
    return { page: 'company', organizationId: segments[2] }
  }
  return { page: 'companies' }
}

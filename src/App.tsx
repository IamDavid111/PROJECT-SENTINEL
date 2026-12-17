import { lazy, Suspense, useEffect, useRef, useState } from 'react'
import type { ReactNode } from 'react'
import type { Session } from '@supabase/supabase-js'

import { getAuthRoute, getCleanHash, getHashRoute, pinAuthRouteToHash, type AuthRoute } from './app/routing'
import { isAdminHash } from './app/adminRouting'
import { supabase } from './lib/supabase'
import { BootLoadingScreen } from './features/workspace/BootLoadingScreen'

// Route-level code splitting: only the active screen (and the shell) is downloaded.
// The boot screen stays eager so the fallback paints immediately.
const DemoRequestPage = lazy(() => import('./features/auth/DemoRequestPage').then((module) => ({ default: module.DemoRequestPage })))
const ForgotPasswordPage = lazy(() => import('./features/auth/ForgotPasswordPage').then((module) => ({ default: module.ForgotPasswordPage })))
const InviteSignupPage = lazy(() => import('./features/auth/InviteSignupPage').then((module) => ({ default: module.InviteSignupPage })))
const PasswordPage = lazy(() => import('./features/auth/PasswordPage').then((module) => ({ default: module.PasswordPage })))
const RegisterPage = lazy(() => import('./features/auth/RegisterPage').then((module) => ({ default: module.RegisterPage })))
const SignInPage = lazy(() => import('./features/auth/SignInPage').then((module) => ({ default: module.SignInPage })))
const LandingPage = lazy(() => import('./features/landing/LandingPage').then((module) => ({ default: module.LandingPage })))
const UiBuilderPage = lazy(() => import('./features/ui-builder/UiBuilderPage').then((module) => ({ default: module.UiBuilderPage })))
const ProtectedApp = lazy(() => import('./features/workspace/ProtectedApp').then((module) => ({ default: module.ProtectedApp })))
const AdminSignInPage = lazy(() => import('./features/platform-admin/AdminSignInPage').then((module) => ({ default: module.AdminSignInPage })))
const PlatformAdminInvitePage = lazy(() => import('./features/platform-admin/PlatformAdminInvitePage').then((module) => ({ default: module.PlatformAdminInvitePage })))
const PlatformAdminApp = lazy(() => import('./features/platform-admin/PlatformAdminApp').then((module) => ({ default: module.PlatformAdminApp })))

export default function App() {
  const [authRoute, setAuthRoute] = useState<AuthRoute | null>(() => getAuthRoute())
  const lastAuthRouteRef = useRef<AuthRoute | null>(authRoute)
  const authEventRevision = useRef(0)
  const [session, setSession] = useState<Session | null>(null)
  const [sessionLoading, setSessionLoading] = useState(true)
  const [isDarkMode, setIsDarkMode] = useState(() => localStorage.getItem('sentinel-theme') === 'dark')
  const [, setHashVersion] = useState(0)

  useEffect(() => {
    const handleHashChange = () => {
      setHashVersion((value) => value + 1)
      const nextRoute = getAuthRoute()
      if (nextRoute) {
        lastAuthRouteRef.current = nextRoute
        setAuthRoute(nextRoute)
        return
      }
      // Supabase clears the whole hash after reading the session out of an
      // email link, which would otherwise drop the invite form on the landing
      // page. No in-app navigation targets an empty hash, so restore the route.
      if (!window.location.hash && lastAuthRouteRef.current) {
        window.location.hash = `#/${lastAuthRouteRef.current}`
        return
      }
      setAuthRoute(null)
    }
    void supabase.auth.getSession().then(({ data: sessionData, error }) => {
      if (authEventRevision.current !== 0) return
      if (error && import.meta.env.DEV) {
        console.error('[Auth] Session restoration failed', {
          code: error.code,
          message: error.message,
        })
      }
      setSession(error ? null : sessionData.session)
      setSessionLoading(false)
    }).catch((caught: unknown) => {
      if (authEventRevision.current !== 0) return
      if (import.meta.env.DEV) {
        console.error('[Auth] Session restoration failed', {
          message: caught instanceof Error ? caught.message : 'Unknown session restoration failure',
        })
      }
      setSession(null)
      setSessionLoading(false)
    })
    const { data } = supabase.auth.onAuthStateChange((event, nextSession) => {
      authEventRevision.current += 1
      setSession(nextSession)
      setSessionLoading(false)
      if (event === 'PASSWORD_RECOVERY') {
        setAuthRoute('reset-password')
        pinAuthRouteToHash('reset-password')
      }
    })
    window.addEventListener('hashchange', handleHashChange)
    return () => {
      window.removeEventListener('hashchange', handleHashChange)
      data.subscription.unsubscribe()
    }
  }, [])

  const toggleTheme = () => {
    setIsDarkMode((current) => {
      const next = !current
      localStorage.setItem('sentinel-theme', next ? 'dark' : 'light')
      return next
    })
  }

  let content: ReactNode
  if (authRoute === 'sign-in') {
    content = <SignInPage userOnly={new URLSearchParams(getCleanHash().split('?')[1] || '').get('mode') === 'user'} />
  } else if (authRoute === 'register') {
    content = <RegisterPage />
  } else if (authRoute === 'forgot-password') {
    content = <ForgotPasswordPage />
  } else if (authRoute === 'reset-password') {
    content = <PasswordPage reset />
  } else if (authRoute === 'change-password') {
    content = <PasswordPage />
  } else if (authRoute === 'invite-signup') {
    content = <InviteSignupPage />
  } else if (authRoute === 'admin-invite') {
    content = <PlatformAdminInvitePage />
  } else if (authRoute === 'demo') {
    content = <DemoRequestPage />
  } else if (isAdminHash(window.location.hash)) {
    if (sessionLoading) content = <BootLoadingScreen label="Checking your session…" isDarkMode={isDarkMode} />
    else if (!session) content = <AdminSignInPage />
    else content = <PlatformAdminApp />
  } else {
    const requestedRoute = getHashRoute()
    const isUiBuilderPath = window.location.pathname.replace(/\/+$/, '').endsWith('/ui-builder')
    if (requestedRoute === 'ui-builder' || isUiBuilderPath) {
      content = <UiBuilderPage isDarkMode={isDarkMode} onToggleTheme={toggleTheme} />
    } else if (requestedRoute === 'mfa') {
      window.location.hash = '#dashboard'
      content = <BootLoadingScreen label="Opening your workspace…" isDarkMode={isDarkMode} />
    } else {
      // These routes show organization-specific pages, so require a signed-in session first.
      // Public pages and account routes are handled elsewhere; ProtectedApp then loads organization access.
      const protectedRoute = requestedRoute === 'dashboard' || requestedRoute === 'report-incident' || requestedRoute === 'incident-detail' || requestedRoute === 'my-reports' || requestedRoute === 'assigned-actions' || requestedRoute === 'investigation-dashboard' || requestedRoute === 'my-account' || requestedRoute === 'my-workspace' || requestedRoute === 'incident-notifications' || requestedRoute === 'lesson-notifications' || requestedRoute === 'ai-assistant' || requestedRoute === 'knowledge' || requestedRoute === 'executive-analytics' || requestedRoute === 'marketplace' || requestedRoute === 'incidents' || requestedRoute === 'corrective-actions' || requestedRoute === 'inspections' || requestedRoute === 'administration' || requestedRoute === 'users' || requestedRoute === 'roles-permissions' || requestedRoute === 'profile' || requestedRoute === 'preferences' || requestedRoute === 'activity-log' || requestedRoute === 'settings' || requestedRoute === 'policy-objectives-register' || requestedRoute === 'legal-compliance-obligations-register' || requestedRoute === 'lessons-learned' || requestedRoute.startsWith('lessons-learned/')
      if (protectedRoute) {
        if (sessionLoading) content = <BootLoadingScreen label="Checking your session…" isDarkMode={isDarkMode} />
        else if (!session) content = <SignInPage />
        else content = <ProtectedApp key={session.user.id} session={session} isDarkMode={isDarkMode} onToggleTheme={toggleTheme} />
      } else {
        content = <LandingPage isDarkMode={isDarkMode} onToggleTheme={toggleTheme} />
      }
    }
  }

  return (
    <Suspense fallback={<BootLoadingScreen label="Opening SentinelQHSE…" isDarkMode={isDarkMode} />}>
      {content}
    </Suspense>
  )
}

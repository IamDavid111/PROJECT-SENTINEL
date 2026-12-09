import { useEffect, useRef, useState } from 'react'

import { cn } from '../../lib/utils'
import { Icon } from './icon'

export interface SearchFieldProps {
  value: string
  onChange: (value: string) => void
  placeholder?: string
  label?: string
  disabled?: boolean
  className?: string
  debounceMs?: number
}

/** Search input with leading icon and clear affordance. */
export function SearchField({
  value,
  onChange,
  placeholder = 'Search…',
  label = 'Search',
  disabled = false,
  className,
  debounceMs = 300,
}: SearchFieldProps) {
  const [draft, setDraft] = useState(value)
  const [previousValue, setPreviousValue] = useState(value)
  const timerRef = useRef<ReturnType<typeof setTimeout> | null>(null)
  if (value !== previousValue) {
    setPreviousValue(value)
    setDraft(value)
  }
  useEffect(() => () => {
    if (timerRef.current) clearTimeout(timerRef.current)
  }, [])
  const update = (next: string) => {
    setDraft(next)
    if (timerRef.current) clearTimeout(timerRef.current)
    if (!debounceMs) {
      onChange(next)
      return
    }
    timerRef.current = setTimeout(() => onChange(next), debounceMs)
  }
  return (
    <div
      className={cn(
        'flex h-9 w-full items-center gap-2 rounded-xl border border-line bg-surface px-3 text-sm text-foreground transition-colors focus-within:border-brand',
        disabled && 'cursor-not-allowed opacity-50',
        className,
      )}
    >
      <Icon name="search" size={16} className="shrink-0 text-muted" />
      <input
        type="search"
        value={draft}
        disabled={disabled}
        aria-label={label}
        onChange={(event) => update(event.target.value)}
        placeholder={placeholder}
        className="h-full min-w-0 flex-1 bg-transparent text-sm text-foreground placeholder:text-muted focus:outline-none focus-visible:outline-none disabled:cursor-not-allowed [&::-webkit-search-cancel-button]:hidden"
      />
      {draft && (
        <button
          type="button"
          aria-label="Clear search"
          onClick={() => {
            if (timerRef.current) clearTimeout(timerRef.current)
            setDraft('')
            onChange('')
          }}
          className="flex h-7 w-7 shrink-0 items-center justify-center rounded-md text-muted hover:bg-surface-soft hover:text-foreground focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-brand/40"
        >
          <Icon name="close" size={14} />
        </button>
      )}
    </div>
  )
}

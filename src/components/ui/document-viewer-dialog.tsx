import { useEffect, useRef, useState } from 'react'
import type { PointerEvent as ReactPointerEvent } from 'react'

import { Button } from './button'
import { Dialog } from './dialog'
import { Icon } from './icon'
import { Input } from './input'
import { Skeleton } from './skeleton'

export type DocumentViewerFile = {
  url: string
  filename: string
  mimeType: string | null
}

export default function DocumentViewerDialog({ file, onClose, description = 'Supporting document', loading = false }: {
  file: DocumentViewerFile
  onClose: () => void
  description?: string
  loading?: boolean
}) {
  const [zoom, setZoom] = useState(1)
  const [rotation, setRotation] = useState(0)
  const [tool, setTool] = useState<'view' | 'draw' | 'text'>('view')
  const [annotationText, setAnnotationText] = useState('Note')
  const [pageCount, setPageCount] = useState<number | null>(null)
  const [frameFailed, setFrameFailed] = useState(false)
  const [downloadError, setDownloadError] = useState('')
  const canvasRef = useRef<HTMLCanvasElement>(null)
  const drawing = useRef(false)
  const [isMobile] = useState(() => window.matchMedia('(max-width: 640px)').matches)
  const isPdf = file.mimeType === 'application/pdf'
  const isPdfOrText = file.mimeType === 'application/pdf' || file.mimeType === 'text/plain'
  const isImage = file.mimeType?.startsWith('image/') ?? false
  const supportsAnnotations = isPdf || isImage

  useEffect(() => {
    if (!isPdf || loading || !file.url) return
    let active = true
    void fetch(file.url).then((response) => response.arrayBuffer()).then((buffer) => {
      const source = new TextDecoder('latin1').decode(new Uint8Array(buffer))
      const pages = source.match(/\/Type\s*\/Page(?!s)\b/g)?.length || null
      if (active) setPageCount(pages)
    }).catch(() => {
      if (active) setPageCount(null)
    })
    return () => { active = false }
  }, [file.url, isPdf, loading])

  useEffect(() => {
    if (loading) return
    const canvas = canvasRef.current
    const surface = canvas?.parentElement
    if (!canvas || !surface) return
    const resize = () => {
      canvas.width = Math.round(surface.clientWidth)
      canvas.height = Math.round(surface.clientHeight)
    }
    resize()
    const observer = new ResizeObserver(resize)
    observer.observe(surface)
    return () => observer.disconnect()
  }, [file.url, isImage, isPdfOrText, loading])

  const download = async () => {
    if (loading || !file.url) return
    setDownloadError('')
    try {
      const response = await fetch(file.url)
      if (!response.ok) throw new Error('Download failed')
      const objectUrl = URL.createObjectURL(await response.blob())
      const anchor = document.createElement('a')
      anchor.href = objectUrl
      anchor.download = file.filename
      anchor.click()
      window.setTimeout(() => URL.revokeObjectURL(objectUrl), 0)
    } catch {
      setDownloadError('The document link has expired or is unavailable. Close the viewer and try again.')
    }
  }
  const print = () => {
    window.open(file.url, '_blank', 'noopener,noreferrer')
  }
  const canvasPoint = (event: ReactPointerEvent<HTMLCanvasElement>) => {
    const bounds = event.currentTarget.getBoundingClientRect()
    return {
      x: (event.clientX - bounds.left) * (event.currentTarget.width / bounds.width),
      y: (event.clientY - bounds.top) * (event.currentTarget.height / bounds.height),
    }
  }
  const startDrawing = (event: ReactPointerEvent<HTMLCanvasElement>) => {
    const canvas = canvasRef.current
    const context = canvas?.getContext('2d')
    if (!canvas || !context || tool === 'view') return
    const point = canvasPoint(event)
    if (tool === 'text') {
      context.fillStyle = '#b42318'
      context.font = '16px sans-serif'
      context.fillText(annotationText.trim() || 'Note', point.x, point.y)
      return
    }
    drawing.current = true
    event.currentTarget.setPointerCapture(event.pointerId)
    context.beginPath()
    context.moveTo(point.x, point.y)
  }
  const draw = (event: ReactPointerEvent<HTMLCanvasElement>) => {
    const context = canvasRef.current?.getContext('2d')
    if (!drawing.current || !context || tool !== 'draw') return
    const point = canvasPoint(event)
    context.lineWidth = 3
    context.lineCap = 'round'
    context.strokeStyle = '#dc2626'
    context.lineTo(point.x, point.y)
    context.stroke()
  }
  const stopDrawing = () => { drawing.current = false }
  const annotationCanvas = supportsAnnotations ? (
    <canvas
      ref={canvasRef}
      className={`absolute inset-0 h-full w-full ${tool === 'view' ? 'pointer-events-none' : 'pointer-events-auto cursor-crosshair'}`}
      onPointerDown={startDrawing}
      onPointerMove={draw}
      onPointerUp={stopDrawing}
      onPointerCancel={stopDrawing}
      aria-label="Temporary document annotations"
    />
  ) : null
  const toolbar = (
    <div className="flex flex-wrap items-center justify-end gap-2">
      {isPdf && <span className="mr-auto text-xs text-muted">{pageCount ? `${pageCount} pages` : 'PDF browser viewer'}</span>}
      <Button type="button" size="sm" variant="outline" onClick={() => setZoom((value) => Math.max(0.25, value - 0.25))} aria-label="Zoom out">
        <Icon name="minus" size={14} />Zoom out
      </Button>
      <span className="min-w-14 text-center text-xs text-muted">{Math.round(zoom * 100)}%</span>
      <Button type="button" size="sm" variant="outline" onClick={() => setZoom((value) => Math.min(4, value + 0.25))} aria-label="Zoom in">
        <Icon name="add" size={14} />Zoom in
      </Button>
      {supportsAnnotations && <Button type="button" size="sm" variant={tool === 'draw' ? 'default' : 'outline'} onClick={() => setTool((value) => value === 'draw' ? 'view' : 'draw')}>
        <Icon name="edit" size={14} />Draw
      </Button>}
      {supportsAnnotations && <Button type="button" size="sm" variant={tool === 'text' ? 'default' : 'outline'} onClick={() => setTool((value) => value === 'text' ? 'view' : 'text')}>Text</Button>}
      <Button type="button" size="sm" variant="outline" onClick={() => setRotation((value) => (value + 90) % 360)}>
        <Icon name="refresh" size={14} />Rotate
      </Button>
      <Button type="button" size="sm" variant="outline" onClick={print} aria-label="Print document">
        <Icon name="print" size={14} />Print
      </Button>
      <Button type="button" size="sm" variant="outline" onClick={() => void download()} aria-label="Download document">
        <Icon name="download" size={14} />Download
      </Button>
    </div>
  )

  return (
    <Dialog
      open
      onClose={onClose}
      title={file.filename}
      description={description}
      className="max-h-[calc(100dvh-2rem)] max-w-5xl overflow-y-auto"
    >
      <div className="grid min-w-0 gap-3">
        {loading ? (
          <div className="grid gap-3" role="status" aria-label="Loading document">
            <Skeleton className="h-9" />
            <Skeleton className="h-[65vh]" />
          </div>
        ) : (
          <>
        {downloadError && <p className="text-sm text-danger" role="alert">{downloadError}</p>}
        {(isPdfOrText || isImage) && toolbar}
        {tool === 'text' && (
          <Input
            aria-label="Annotation text"
            value={annotationText}
            onChange={(event) => setAnnotationText(event.target.value)}
            placeholder="Type a temporary note, then click the document"
          />
        )}
        {isPdf && (isMobile || frameFailed) && (
          <div className="flex flex-wrap items-center gap-2 rounded-lg border border-line bg-surface-soft p-3">
            <p className="mr-auto text-sm text-muted">If the PDF frame is unavailable on this phone, use either option below.</p>
            <a href={file.url} target="_blank" rel="noopener noreferrer" className="inline-flex h-9 items-center rounded-xl border border-line px-3 text-sm font-medium">Open in new tab</a>
            <Button size="sm" variant="outline" onClick={() => void download()}>Download</Button>
          </div>
        )}
        {isPdfOrText ? (
          <div className="relative h-[65vh] overflow-auto rounded-lg border border-line bg-white">
            <iframe
              title={file.filename}
              src={file.url}
              onError={() => setFrameFailed(true)}
              className="h-full rounded-lg bg-white"
              style={{
                width: `${zoom * 100}%`,
                transform: `rotate(${rotation}deg)`,
                transformOrigin: 'center',
              }}
            />
            {annotationCanvas}
          </div>
        ) : isImage ? (
          <>
            <div className="relative flex h-[65vh] items-center justify-center overflow-auto rounded-lg border border-line bg-surface-soft p-3">
              <img
                src={file.url}
                alt={file.filename}
                className="max-h-none max-w-none transition-transform"
                style={{ transform: `scale(${zoom}) rotate(${rotation}deg)`, transformOrigin: 'center' }}
              />
              {annotationCanvas}
            </div>
          </>
        ) : (
          <div className="grid justify-items-start gap-3 rounded-xl border border-line bg-surface-soft p-5">
            <p className="text-sm text-muted">Preview is not available for this file type. Download the document to view it.</p>
            <Button type="button" size="sm" variant="outline" onClick={() => void download()}>
              <Icon name="download" size={14} />Download
            </Button>
          </div>
        )}
          </>
        )}
      </div>
    </Dialog>
  )
}

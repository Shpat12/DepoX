import { useEffect, useRef, useState } from 'react'
import { BrowserMultiFormatReader, type IScannerControls } from '@zxing/browser'

/** Skanimi me kamerë, i njëjtë në iOS dhe Android. I njëjti kod nuk lexohet dy herë brenda 1.5 sekondash. */
export default function Scanner({ onCode }: { onCode: (code: string) => void }) {
  const video = useRef<HTMLVideoElement>(null)
  const cb = useRef(onCode)
  cb.current = onCode
  const [error, setError] = useState('')
  useEffect(() => {
    let controls: IScannerControls | undefined, dead = false, last = '', at = 0
    new BrowserMultiFormatReader().decodeFromConstraints({ video: { facingMode: 'environment' } }, video.current!, r => {
      if (!r || dead) return
      const t = r.getText()
      if (t === last && Date.now() - at < 1500) return
      last = t
      at = Date.now()
      cb.current(t)
    }).then(c => { controls = c; if (dead) c.stop() }, () => setError('Kamera nuk u hap. Lejoni kamerën në shfletues; funksionon vetëm me HTTPS.'))
    return () => { dead = true; controls?.stop() }
  }, [])
  return error ? <div className="note bad">{error}</div> : <video ref={video} className="scan" muted playsInline />
}

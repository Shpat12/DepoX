import { createRoot } from 'react-dom/client'
import { BrowserRouter } from 'react-router-dom'
import { registerSW } from 'virtual:pwa-register'
import App from './App'
import { toast } from './ui'
import './styles.css'

// Përditësimi nuk e rifreskon faqen vetë: arkëtari mund të jetë në mes të një shitjeje.
const update = registerSW({ onNeedRefresh: () => toast('Ka version të ri të programit.', { action: { label: 'Përditëso', run: () => update(true) } }) })

createRoot(document.getElementById('root')!).render(<BrowserRouter><App /></BrowserRouter>)

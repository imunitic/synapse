import { ConfigProvider } from '../state/ConfigProvider.tsx'
import { DiagnosisProvider } from '../state/DiagnosisProvider.tsx'
import { Shell } from '../layout/Shell.tsx'

// The whole app: the shell inside the providers of the settings and of the setup's diagnosis.
export function App() {
  return (
    <ConfigProvider>
      <DiagnosisProvider>
        <Shell />
      </DiagnosisProvider>
    </ConfigProvider>
  )
}

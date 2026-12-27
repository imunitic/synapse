// The switch that shows a note or a documentation page at the full width.
export function WideSwitch({
  wide,
  onChange,
  subject,
}: {
  // What it widens, as its name says it.
  subject: 'note' | 'page'
  wide: boolean
  onChange: (wide: boolean) => void
}) {
  return (
    <button
      role="switch"
      aria-checked={wide}
      aria-label={`Wide ${subject}`}
      title={`Show the ${subject} at ${wide ? 'reading' : 'the full'} width`}
      className="wide-switch"
      onClick={() => onChange(!wide)}
    >
      <span className="switch-track" aria-hidden="true">
        <span className="switch-knob" />
      </span>
      <span className="small">Wide</span>
    </button>
  )
}

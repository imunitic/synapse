// Stroke icons, drawn at 24 by 24 and sized by the caller. They are decoration:
// the button around each one carries the accessible name.

import type { ReactNode } from 'react'

function Icon({ size = 18, children }: { size?: number; children: ReactNode }) {
  return (
    <svg
      width={size}
      height={size}
      viewBox="0 0 24 24"
      fill="none"
      stroke="currentColor"
      strokeWidth={1.8}
      strokeLinecap="round"
      strokeLinejoin="round"
      aria-hidden="true"
    >
      {children}
    </svg>
  )
}

// A window with a side column: the side panel.
export const SidebarIcon = () => (
  <Icon>
    <rect x="3" y="4" width="18" height="16" rx="2" />
    <path d="M9 4v16" />
  </Icon>
)

// The same as the sidebar icon, with the line on the right: the sidebar that opens there.
export const RightSidebarIcon = () => (
  <Icon>
    <rect x="3" y="4" width="18" height="16" rx="2" />
    <path d="M15 4v16" />
  </Icon>
)

// An open book: the documentation.
export const DocsIcon = () => (
  <Icon>
    <path d="M12 6.5C10 5 7 4.5 3.5 5v13c3.5-.5 6.5 0 8.5 1.5 2-1.5 5-2 8.5-1.5V5C17 4.5 14 5 12 6.5z" />
    <path d="M12 6.5v13" />
  </Icon>
)

// Lines of text: the definitions.
export const DefinitionsIcon = () => (
  <Icon>
    <path d="M4 6h16M4 12h16M4 18h10" />
  </Icon>
)

// A play triangle: the runs.
export const ExecutionsIcon = () => (
  <Icon>
    <path d="M7 5l12 7-12 7z" />
  </Icon>
)

// A prompt and a cursor: the terminals.
export const TerminalIcon = () => (
  <Icon>
    <path d="M5 7l5 5-5 5M12 17h7" />
  </Icon>
)

// Points down when something is open and right when it is shut.
export const ChevronIcon = ({ open }: { open: boolean }) => (
  <Icon size={14}>
    <path d={open ? 'M6 9l6 6 6-6' : 'M9 6l6 6-6 6'} />
  </Icon>
)

// A folder, open or shut.
export const FolderIcon = ({ open }: { open: boolean }) => (
  <Icon size={15}>
    {open ? (
      <path d="M3 8a2 2 0 012-2h4l2 2h8a2 2 0 012 2v1H7.5a2 2 0 00-1.9 1.4L3 18V8zM3 18l2.6-6.6A2 2 0 017.5 10H22l-2.4 7.4A2 2 0 0117.7 19H5a2 2 0 01-2-1z" />
    ) : (
      <path d="M3 7a2 2 0 012-2h4l2 2h8a2 2 0 012 2v8a2 2 0 01-2 2H5a2 2 0 01-2-2V7z" />
    )}
  </Icon>
)

// A page with a folded corner: a note.
export const NoteIcon = () => (
  <Icon size={15}>
    <path d="M7 3h7l5 5v11a2 2 0 01-2 2H7a2 2 0 01-2-2V5a2 2 0 012-2z" />
    <path d="M14 3v5h5M9 13h6M9 17h6" />
  </Icon>
)

// A globe: what holds everywhere.
export const GlobeIcon = () => (
  <Icon size={15}>
    <circle cx="12" cy="12" r="9" />
    <path d="M3 12h18M12 3c3 3 3 15 0 18M12 3c-3 3-3 15 0 18" />
  </Icon>
)

// A flag: where a topic stands.
export const FlagIcon = () => (
  <Icon size={15}>
    <path d="M5 21V4h13l-3 4.5 3 4.5H5" />
  </Icon>
)

// A light bulb: something that was learned.
export const BulbIcon = () => (
  <Icon size={15}>
    <path d="M9 15.5a6 6 0 1 1 6 0V18H9zM10 21h4" />
  </Icon>
)

// A pin: something that is pinned.
export const PinIcon = () => (
  <Icon size={15}>
    <path d="M9 4h6l-1 6 4 4H6l4-4zM12 14v7" />
  </Icon>
)

// A clock with an arrow back: something that happened.
export const HistoryIcon = () => (
  <Icon size={15}>
    <path d="M4 12a8 8 0 1 0 2.3-5.7M4 4v5h5M12 8v4l3 2" />
  </Icon>
)

// A book: the vault.
export const VaultIcon = () => (
  <Icon>
    <path d="M5 4h11a3 3 0 013 3v13H8a3 3 0 01-3-3V4z" />
    <path d="M5 17a3 3 0 013-3h11M9 8h6" />
  </Icon>
)

// The two halves are closed shapes, which the rail fills while the brain is used.
export const BrainIcon = () => (
  <Icon>
    <path d="M12 6a2.7 2.7 0 0 0-5.2-.9 3.2 3.2 0 0 0-2.3 4.6 3.6 3.6 0 0 0 .3 5.6 3.3 3.3 0 0 0 3.6 4A2.4 2.4 0 0 0 12 18z" />
    <path d="M12 6a2.7 2.7 0 0 1 5.2-.9 3.2 3.2 0 0 1 2.3 4.6 3.6 3.6 0 0 1-.3 5.6 3.3 3.3 0 0 1-3.6 4A2.4 2.4 0 0 1 12 18z" />
  </Icon>
)

// A folded map: the map of the brain.
export const MapIcon = () => (
  <Icon>
    <path d="M9 5l-5 2v12l5-2 6 2 5-2V5l-5 2zM9 5v12M15 7v12" />
  </Icon>
)

// A face: the personality of the brain.
export const PersonalityIcon = () => (
  <Icon>
    <circle cx="12" cy="12" r="8" />
    <path d="M9 9.5v1M15 9.5v1M8.5 14a4.2 4.2 0 0 0 7 0" />
  </Icon>
)

// A house: the Home page.
export const HomeIcon = () => (
  <Icon>
    <path d="M4 11l8-7 8 7M6 10v9h12v-9M10 19v-5h4v5" />
  </Icon>
)

export const AccountIcon = () => (
  <Icon>
    <circle cx="12" cy="8" r="4" />
    <path d="M4 20c1.5-3.5 4.5-5 8-5s6.5 1.5 8 5" />
  </Icon>
)

// Two sliders: the settings.
export const SettingsIcon = () => (
  <Icon>
    <path d="M4 7h10M18 7h2M4 17h2M10 17h10" />
    <circle cx="16" cy="7" r="2" />
    <circle cx="8" cy="17" r="2" />
  </Icon>
)

// A plus: something is added.
export const PlusIcon = () => (
  <Icon size={16}>
    <path d="M12 5v14M5 12h14" />
  </Icon>
)

// A pencil: something is edited.
export const PencilIcon = () => (
  <Icon size={16}>
    <path d="M4 20l1-4L16.5 4.5a2.1 2.1 0 0 1 3 3L8 19l-4 1z" />
    <path d="M14.5 6.5l3 3" />
  </Icon>
)

// A bin: something is removed.
export const TrashIcon = () => (
  <Icon size={16}>
    <path d="M4 7h16M10 11v6M14 11v6" />
    <path d="M6 7l1 12.5a1.5 1.5 0 0 0 1.5 1.5h7a1.5 1.5 0 0 0 1.5-1.5L18 7" />
    <path d="M9 7V4.5h6V7" />
  </Icon>
)

// Two sheets: something is copied.
export const CopyIcon = () => (
  <Icon size={16}>
    <rect x="8" y="8" width="12" height="12" rx="1.5" />
    <path d="M16 8V5.5A1.5 1.5 0 0 0 14.5 4h-9A1.5 1.5 0 0 0 4 5.5v9A1.5 1.5 0 0 0 5.5 16H8" />
  </Icon>
)

// An arrow down into a tray: something is brought in.
export const ImportIcon = () => (
  <Icon size={16}>
    <path d="M12 4v11M7.5 10.5L12 15l4.5-4.5" />
    <path d="M4 15v3.5A1.5 1.5 0 0 0 5.5 20h13a1.5 1.5 0 0 0 1.5-1.5V15" />
  </Icon>
)

// A filled triangle: something is run.
export const PlayIcon = () => (
  <Icon size={16}>
    <path d="M8 5.5v13l10.5-6.5z" />
  </Icon>
)

// An arrow up.
export const ArrowUpIcon = () => (
  <Icon size={14}>
    <path d="M12 19V5M6 11l6-6 6 6" />
  </Icon>
)

// An arrow down.
export const ArrowDownIcon = () => (
  <Icon size={14}>
    <path d="M12 5v14M6 13l6 6 6-6" />
  </Icon>
)

// An arrow that turns back to where it came from.
export const BackIcon = () => (
  <Icon size={16}>
    <path d="M9 6L4 11l5 5" />
    <path d="M4 11h10.5a5 5 0 0 1 0 10H12" />
  </Icon>
)

// An arrow to the left.
export const ArrowLeftIcon = () => (
  <Icon size={16}>
    <path d="M19 12H5M11 6l-6 6 6 6" />
  </Icon>
)

// An arrow to the right.
export const ArrowRightIcon = () => (
  <Icon size={16}>
    <path d="M5 12h14M13 6l6 6-6 6" />
  </Icon>
)

// A check mark: something is done.
export const CheckIcon = () => (
  <Icon size={16}>
    <path d="M5 12.5l4.5 4.5L19 7.5" />
  </Icon>
)

// A cross: something is closed.
export const CloseIcon = () => (
  <Icon size={12}>
    <path d="M6 6l12 12M18 6L6 18" />
  </Icon>
)

// A check in a circle: outlined for what can be marked, filled for what is.
export const CheckCircleIcon = ({ size = 16 }: { size?: number }) => (
  <Icon size={size}>
    <circle cx="12" cy="12" r="9" />
    <path d="M8 12.5l2.7 2.7L16 9.5" />
  </Icon>
)

// The check in a filled circle: what is marked.
export const CheckCircleFilledIcon = () => (
  <Icon size={16}>
    <circle cx="12" cy="12" r="9" fill="currentColor" />
    <path d="M8 12.5l2.7 2.7L16 9.5" stroke="var(--main)" />
  </Icon>
)

// An arrow round a circle: something is read again.
export const RefreshIcon = () => (
  <Icon size={16}>
    <path d="M20 12a8 8 0 1 1-2.3-5.7" />
    <path d="M20 4v5h-5" />
  </Icon>
)

// A pipeline step's mark in the diagram: three boxes in a row, the pipeline it runs.
export const PipelineIcon = () => (
  <Icon size={14}>
    <rect x="2" y="9" width="5" height="6" rx="1" />
    <rect x="9.5" y="9" width="5" height="6" rx="1" />
    <rect x="17" y="9" width="5" height="6" rx="1" />
  </Icon>
)

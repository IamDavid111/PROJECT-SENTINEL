import { useRef, useState } from 'react'

import chimaPhoto from '../../assets/team/chima.jpg'

type TeamMember = {
  name: string
  role: string
  department: string
  bio?: string
  photo?: string
  linkedin?: string
  coordinator?: string // fill in once confirmed, e.g. 'Data Analytics Coordinator'
}

// To add a photo: put it in src/assets/team, import it above, then set `photo`.
const TEAM: TeamMember[] = [
  {
    name: 'Victor Okubowei Alabrah',
    role: 'Project Technical Lead and Lead Software Engineer',
    department: 'Software Engineering',
  },
  {
    name: 'Chima Bartholomew Akpa',
    role: 'Software Engineer, Application Developer and Scrum Master',
    department: 'Software Engineering',
    bio: 'Builds, tests and improves SentinelQHSE’s features, and helps the team run its sessions and meetings as Scrum Master. Holds a BTech in Engineering Physics from the Federal University of Technology, Minna, and has a background in data analysis.',
    photo: chimaPhoto,
    linkedin: 'https://www.linkedin.com/in/chima-bartholomew-akpa/',
  },
  { name: 'Onuoha Chidera Favour', role: 'Data Analytics', department: 'Data Analytics' },
  { name: 'Njoku Chinedu Frank Zion', role: 'Data Analyst', department: 'Data Analytics' },
  { name: 'Tariebi Queeneth Ekadi', role: 'Business Intelligence Analyst', department: 'Data Analytics' },
  { name: 'Nwajiobi Chinazo Desmond', role: 'Data Quality and Reporting Analyst', department: 'Data Analytics' },
  { name: 'Fortune Idorenyin Effiong', role: 'DevOps Engineer', department: 'Cloud Engineering' },
  { name: 'Nnabugo Progress Philips', role: 'Cloud Infrastructure Engineer', department: 'Cloud Engineering' },
]

const initials = (name: string) => name.split(' ').slice(0, 2).map((part) => part[0]).join('')

function TeamCard({ member }: { member: TeamMember }) {
  const [open, setOpen] = useState(false)
  const photoDialog = useRef<HTMLDialogElement>(null)

  return (
    <li className="relative flex cursor-pointer flex-col rounded-card border border-line bg-surface p-6 transition hover:-translate-y-1 hover:border-brand hover:bg-surface-soft motion-reduce:transform-none">
      {member.photo ? (
        <button
          type="button"
          onClick={() => photoDialog.current?.showModal()}
          aria-label={`View ${member.name}'s photo`}
          className="relative z-10 h-24 w-24 cursor-zoom-in rounded-full focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-brand"
        >
          <img src={member.photo} alt="" loading="lazy" className="h-24 w-24 rounded-full border-2 border-brand/40 object-cover" />
        </button>
      ) : (
        <span className="grid h-24 w-24 place-items-center rounded-full bg-brand/10 font-display text-2xl font-semibold text-brand" aria-hidden="true">
          {initials(member.name)}
        </span>
      )}

      <h3 className="mt-4 font-display text-lg font-semibold text-foreground">{member.name}</h3>
      <p className="mt-1 text-sm font-medium text-brand">{member.role}</p>
      <p className="mt-0.5 text-xs text-muted">{member.department}</p>
      {member.coordinator && <p className="mt-1 text-xs font-semibold text-foreground">{member.coordinator}</p>}

      {/* The after: classes stretch this button over the whole card */}
      <button
        type="button"
        onClick={() => setOpen((value) => !value)}
        aria-expanded={open}
        className="mt-4 self-start text-sm font-semibold text-muted after:absolute after:inset-0 after:rounded-card focus-visible:outline-none focus-visible:after:ring-2 focus-visible:after:ring-brand"
      >
        {open ? 'Hide bio' : 'Read bio'}
      </button>

      {open && (
        <div className="mt-3 grid gap-3">
          <p className="text-sm leading-relaxed text-muted">{member.bio ?? 'Bio coming soon.'}</p>
          {member.linkedin ? (
            <a
              href={member.linkedin}
              target="_blank"
              rel="noopener noreferrer"
              className="relative z-10 justify-self-start text-sm font-semibold text-brand underline underline-offset-4"
            >
              View LinkedIn profile
            </a>
          ) : (
            <span className="text-sm text-muted">LinkedIn coming soon</span>
          )}
        </div>
      )}

      {member.photo && (
        <dialog
          ref={photoDialog}
          onClick={() => photoDialog.current?.close()}
          aria-label={`Photo of ${member.name}`}
          className="relative z-20 m-auto cursor-zoom-out rounded-card bg-transparent p-0 backdrop:bg-black/80"
        >
          <img src={member.photo} alt={member.name} className="max-h-[85vh] w-[min(90vw,500px)] rounded-card object-contain" />
        </dialog>
      )}
    </li>
  )
}

export function TeamSection() {
  return (
    <section id="team" className="border-t border-line bg-surface py-20">
      <div className="mx-auto w-full max-w-7xl px-4 sm:px-6 lg:px-8">
        <div className="max-w-3xl">
          <h2 className="font-display text-3xl font-semibold tracking-tight text-foreground sm:text-4xl">
            Meet the team building SentinelQHSE
          </h2>
          <p className="mt-3 text-base leading-relaxed text-muted">
            Software, data and cloud specialists working together to make workplaces safer.
          </p>
        </div>

        <ul className="mt-10 grid items-start gap-4 sm:grid-cols-2 lg:grid-cols-4">
          {TEAM.map((member) => (
            <TeamCard key={member.name} member={member} />
          ))}
        </ul>
      </div>
    </section>
  )
}
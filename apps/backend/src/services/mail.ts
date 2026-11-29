import { Resend } from 'resend'
import { log } from '../lib/log'

export interface Mail {
  to: string
  subject: string
  text: string
  html: string
}

export interface MailServiceOptions {
  /** Resend API key. Without one nothing is sent. */
  apiKey?: string
  /** Sender, e.g. `maimoni <no-reply@example.com>`; its domain has to be verified in Resend. */
  from?: string
}

export interface MailService {
  /** Sends one email. Failures are logged, never thrown. */
  send: (mail: Mail) => Promise<void>
}

/** Resend's shared sender: needs no verified domain, but only delivers to the Resend account's own address. */
const DEFAULT_FROM = 'maimoni <onboarding@resend.dev>'

/** Sends email through Resend. */
export function createMailService({ apiKey, from }: MailServiceOptions = {}): MailService {
  const resend = apiKey ? new Resend(apiKey) : null
  return {
    async send({ to, subject, text, html }) {
      if (!resend) {
        log.warn('RESEND_API_KEY is not set, email not sent')
        return
      }
      try {
        const { error } = await resend.emails.send({ from: from || DEFAULT_FROM, to: [to], subject, text, html }, { signal: AbortSignal.timeout(10_000) })
        if (error)
          throw new Error(`${error.name}: ${error.message}`)
      }
      catch (error) {
        log.withError(error).error('sending email failed')
      }
    },
  }
}

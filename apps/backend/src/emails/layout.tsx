import type { ReactNode } from 'react'
import { Body, Button, Container, Head, Heading, Html, Link, Preview, Section, Text } from '@react-email/components'

/** The web app's dark theme (apps/frontend/app/assets/css/main.css), as hex for email clients. */
export const colors = {
  /** neutral-950, the page. */
  background: '#0a0a0a',
  /** neutral-900, the card. */
  surface: '#171717',
  /** neutral-800. */
  border: '#262626',
  /** neutral-50, headings and the button. */
  highlighted: '#fafafa',
  /** neutral-100, body text. */
  text: '#f5f5f5',
  /** neutral-400. */
  muted: '#a3a3a3',
  /** neutral-500. */
  dimmed: '#737373',
}

/** The app's Inter when it is installed, the system's sans otherwise: most clients drop web fonts. */
const fontFamily = 'Inter, -apple-system, BlinkMacSystemFont, \'Segoe UI\', Roboto, Helvetica, Arial, sans-serif'

export interface MailLayoutProps {
  /** Inbox preview line, shown after the subject. */
  preview: string
  heading: string
  /** The message, as paragraphs. */
  children: ReactNode
  /** The one thing the email asks for. Its URL is also printed for clients that block the button. */
  action?: { label: string, url: string }
  /** Small print under the action: how long it lasts, what to do if it wasn't expected. */
  footnote?: ReactNode
}

/** A paragraph of a maimoni email. */
export function Paragraph({ children }: { children: ReactNode }) {
  return <Text style={{ margin: '0 0 16px', fontSize: '15px', lineHeight: '24px', color: colors.text }}>{children}</Text>
}

/** Every maimoni email: the wordmark over a card with the heading, the message and an optional action. */
export function MailLayout({ preview, heading, children, action, footnote }: MailLayoutProps) {
  return (
    <Html lang="pt-BR">
      <Head>
        <meta name="color-scheme" content="dark" />
        <meta name="supported-color-schemes" content="dark" />
      </Head>
      <Preview>{preview}</Preview>
      <Body style={{ margin: 0, padding: '40px 16px', backgroundColor: colors.background, fontFamily }}>
        <Container style={{ maxWidth: '480px' }}>
          <Text style={{ margin: '0 0 24px', fontSize: '22px', fontWeight: 700, letterSpacing: '-0.5px', color: colors.highlighted }}>
            maimoni
          </Text>
          <Section style={{ padding: '32px 28px', backgroundColor: colors.surface, border: `1px solid ${colors.border}`, borderRadius: '12px' }}>
            <Heading as="h1" style={{ margin: '0 0 16px', fontSize: '22px', lineHeight: '30px', fontWeight: 600, letterSpacing: '-0.3px', color: colors.highlighted }}>
              {heading}
            </Heading>
            {children}
            {action && (
              <>
                <Button
                  href={action.url}
                  style={{ display: 'inline-block', margin: '8px 0 24px', padding: '12px 20px', borderRadius: '8px', backgroundColor: colors.highlighted, color: colors.background, fontSize: '15px', fontWeight: 600, textDecoration: 'none' }}
                >
                  {action.label}
                </Button>
                {/* The plain text version already prints the URL next to the action. */}
                <Text data-skip-in-text style={{ margin: 0, fontSize: '13px', lineHeight: '20px', color: colors.muted }}>
                  Se o botão não funcionar, abra este endereço:
                  <br />
                  <Link href={action.url} style={{ color: colors.text, wordBreak: 'break-all' }}>{action.url}</Link>
                </Text>
              </>
            )}
          </Section>
          {footnote && (
            <Text style={{ margin: '20px 4px 0', fontSize: '13px', lineHeight: '20px', color: colors.dimmed }}>{footnote}</Text>
          )}
        </Container>
      </Body>
    </Html>
  )
}

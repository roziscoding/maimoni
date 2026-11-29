import type { ReactElement } from 'react'
import type { Mail } from '../services/mail'
import { render } from '@react-email/components'
import { MailLayout, Paragraph } from './layout'

/** Renders an email component into the HTML and plain text versions that are sent together. */
async function mail(to: string, subject: string, body: ReactElement): Promise<Mail> {
  const [html, text] = await Promise.all([
    render(body),
    render(body, { plainText: true, htmlToTextOptions: { selectors: [{ selector: 'h1', options: { uppercase: false } }] } }),
  ])
  return { to, subject, html, text }
}

/** "1 hora", "2 horas", "30 minutos": how long a link lasts. */
function duration(seconds: number) {
  if (seconds % 3600 === 0)
    return seconds === 3600 ? '1 hora' : `${seconds / 3600} horas`
  const minutes = Math.round(seconds / 60)
  return minutes === 1 ? '1 minuto' : `${minutes} minutos`
}

export interface LinkMailOptions {
  to: string
  url: string
  /** How long the link works, in seconds. */
  expiresIn: number
}

/** The link someone asked for to choose a new password. */
export function passwordResetMail({ to, url, expiresIn }: LinkMailOptions) {
  return mail(to, 'Redefinir sua senha do maimoni', (
    <MailLayout
      preview="Use o link para escolher uma nova senha."
      heading="Redefinir sua senha"
      action={{ label: 'Escolher uma nova senha', url }}
      footnote={`O link vale por ${duration(expiresIn)}. Se você não pediu para redefinir a senha, ignore este e-mail: a senha atual continua a mesma.`}
    >
      <Paragraph>Recebemos um pedido para redefinir a senha da sua conta no maimoni.</Paragraph>
    </MailLayout>
  ))
}

/** The first email of a user an admin created without a password: the same link, to choose their first one. */
export function welcomeMail({ to, url, expiresIn, name }: LinkMailOptions & { name: string }) {
  const first = name.trim().split(/\s+/)[0]
  return mail(to, 'Sua conta no maimoni está pronta', (
    <MailLayout
      preview="Escolha uma senha para começar a usar o maimoni."
      heading={first ? `Boas-vindas ao maimoni, ${first}` : 'Boas-vindas ao maimoni'}
      action={{ label: 'Escolher minha senha', url }}
      footnote={`O link vale por ${duration(expiresIn)}. Se ele expirar, toque em "Esqueceu a senha?" na tela de entrada para receber outro.`}
    >
      <Paragraph>{`Criamos uma conta para você com o e-mail ${to}.`}</Paragraph>
      <Paragraph>O maimoni organiza as contas do mês e mostra quanto você pode gastar por dia, no navegador e no celular. Para começar, escolha uma senha.</Paragraph>
    </MailLayout>
  ))
}

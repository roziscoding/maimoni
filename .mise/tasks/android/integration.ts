#!/usr/bin/env bun
//MISE description="Exercise Android account and sync against an isolated in-memory backend"
//MISE dir="{{config_root}}"
import { createTestUser, setup, testPassword } from '../../../apps/backend/test/setup'

// The backend fixture supplies its own in-memory PGlite, fake currencies and mail sink.
const { app, db, auth, mails } = await setup(6, { AUTH_SIGNUP_ENABLED: 'true' })
const admin = await createTestUser(auth, 'admin@example.org')
await (await auth.$context).internalAdapter.updateUser(admin.id, { role: 'admin' })
const run = crypto.randomUUID()
const server = Bun.serve({
  hostname: '127.0.0.1',
  port: 0,
  async fetch(request) {
    const path = new URL(request.url).pathname
    if (path === '/api/integration-id')
      return Response.json({ run })
    if (path === '/api/integration-mail' && request.headers.get('X-Test-Run') === run) {
      for (let i = 0; i < 100; i++) {
        const mail = mails.find(item => item.to === 'reset@example.org')
        if (mail)
          return Response.json({ link: mail.text.match(/https?:\S+/)?.[0] })
        await Bun.sleep(25)
      }
      return new Response(null, { status: 404 })
    }
    return app.fetch(request)
  },
})

try {
  const tests = Bun.spawn([
    './gradlew', '--no-daemon', '-Pkotlin.compiler.execution.strategy=in-process',
    ':app:testDebugUnitTest', '--tests', 'app.maimoni.android.IntegrationTest', '--rerun',
  ], {
    cwd: 'apps/android',
    env: { ...Bun.env, MAIMONI_INTEGRATION_PORT: String(server.port), MAIMONI_INTEGRATION_ID: run, MAIMONI_TEST_PASSWORD: testPassword },
    stdout: 'inherit',
    stderr: 'inherit',
  })
  process.exitCode = await tests.exited
}
finally {
  await server.stop(true)
  await db.$client.close()
}

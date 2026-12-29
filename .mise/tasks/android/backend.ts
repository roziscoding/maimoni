#!/usr/bin/env bun
//MISE description="Serve an isolated, temporary backend for the Android emulator"
//MISE dir="{{config_root}}"
import { setup } from '../../../apps/backend/test/setup'

const { app } = await setup(6, { AUTH_SIGNUP_ENABLED: 'true' }, { enablePurge: true })
Bun.serve({ hostname: '127.0.0.1', port: 3001, fetch: app.fetch })
console.log('Android emulator backend running on localhost:3001. Data is discarded on exit.')

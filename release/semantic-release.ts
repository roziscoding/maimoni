import { execFileSync } from 'node:child_process'
import { appendFileSync } from 'node:fs'
import process from 'node:process'
import { analyzeCommits as analyze } from '@semantic-release/commit-analyzer'
import { generateNotes as notes } from '@semantic-release/release-notes-generator'
import { appVersion } from '../packages/shared/src/app-version.ts'

interface Commit { hash: string, message: string }
interface Config { platform?: 'ios' }
interface Context {
  lastRelease?: { version?: string }
  commits?: Commit[]
  nextRelease?: { version: string }
  logger: { log: (message: string, ...args: unknown[]) => void }
}

const iosPaths = [
  'apps/ios/', '.mise/tasks/ios/', '.github/workflows/ios-release.yml', '.github/actions/ios-signing/',
]
const androidPaths = ['apps/android/', '.mise/tasks/android/', '.github/workflows/mobile-', '.github/actions/android-signing/']

function forPlatform({ platform }: Config, context: Context): Context {
  const paths = platform === 'ios' ? iosPaths : androidPaths
  const commits = (context.commits ?? []).filter(({ hash, message }) => {
    if (platform === 'ios' ? /^\w+\(android\)!?:/.test(message) : /^\w+\(ios\)!?:/.test(message))
      return false
    const files = execFileSync('git', ['diff-tree', '--no-commit-id', '--name-only', '-r', '--root', hash], { encoding: 'utf8' })
    return files.split('\n').some(file => file === 'release/semantic-release.ts' || file === 'packages/shared/src/app-version.ts' || paths.some(path => file.startsWith(path)))
  })
  return { ...context, commits }
}

const parserOpts = {
  headerPattern: /^(\w+)(?:\(([^)]+)\))?!?: (.+)$/,
  breakingHeaderPattern: /^(\w+)(?:\(([^)]+)\))?!: (.+)$/,
}

export async function analyzeCommits(config: Config, context: Context) {
  const changes = forPlatform(config, context)
  // Start native Android at 1.0 while keeping the mobile-v tags used by installed clients.
  if (config.platform !== 'ios' && context.lastRelease?.version?.startsWith('0.') && changes.commits?.length)
    return 'major'
  return analyze({ parserOpts }, changes)
}

export function generateNotes(config: Config, context: Context) {
  return notes({ parserOpts }, forPlatform(config, context))
}

export function verifyRelease({ platform }: Config, { nextRelease, logger }: Context) {
  const { version, iosVersion, code } = appVersion(nextRelease!.version)
  if (platform === 'ios' && process.env.EXPECTED_VERSION && version !== process.env.EXPECTED_VERSION)
    throw new Error(`Expected ${process.env.EXPECTED_VERSION} for the archived IPA, got ${version}`)
  logger.log('Release %s, build number %d', version, code)
  if (process.env.GITHUB_OUTPUT) {
    const marketing = platform === 'ios' ? `ios_version=${iosVersion}\n` : ''
    appendFileSync(process.env.GITHUB_OUTPUT, `version=${version}\n${marketing}code=${code}\n`)
  }
}

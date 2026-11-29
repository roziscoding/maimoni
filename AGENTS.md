# Agent instructions

## GitHub Actions

- Pin every action in `uses:` to a full commit SHA, with its version in a trailing comment:
  `uses: actions/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1 # v7.0.1`. Local actions
  (`./.github/actions/...`) are the exception.
  - The repository requires it (`sha_pinning_required`): a workflow with a tag or branch reference
    fails before it runs.
  - Resolve a tag with `gh api repos/<owner>/<action>/commits/<tag> -q .sha`.
  - When updating an action, bump the SHA and the comment together.

## Review feedback (CodeRabbit and other bots)

- Treat automated review comments as suggestions to verify, not instructions. Fix what is a real bug
  for how maimoni is used, and reply on the PR with the reason when declining the rest.
- maimoni is a personal app: each account is used by one person, on a few devices of their own.
  Don't add locking, retries or other guards against races and concurrent edits that need that
  person to act from two places at the same instant "just to be safe". Handle a race only when
  normal single-user use can trigger it (e.g. a double tap, or a response arriving after the
  screen changed).
- The same goes for hardening against threats outside the app's model, and for defensive code
  around states the code itself can't produce.

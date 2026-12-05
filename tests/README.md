# Tests — DevOps Academy

E2E and integration tests for the site and API, built on **Playwright**. The folder is self-contained: it has its own `package.json`, lockfile, and `node_modules` — nothing at the repo root is needed to run it.

---

## Directory structure — what every file does

```
tests/
├── playwright.config.ts    # Playwright config: test dir, 3 browser projects,
│                           #   parallel runs, CI retries, traces/screenshots
├── package.json            # Test dependencies + npm scripts (run helpers)
├── package-lock.json       # Locked dependency versions
├── api-smoke.js            # Plain Node smoke test — one POST to /api/enroll
├── e2e/                    # The actual test specs (6 files)
│   ├── api.spec.ts         # API endpoint tests
│   ├── auth.spec.ts        # Admin login/auth flow tests
│   ├── bugs.spec.ts        # Regression tests for previously found bugs
│   ├── buttons.spec.ts     # UI interaction tests (buttons, forms)
│   ├── infrastructure.spec.ts  # Infra checks (health, TLS, headers)
│   └── pages.spec.ts       # Page rendering tests (all site pages)
├── playwright-report/      # (generated) HTML test report — gitignored
└── test-results/           # (generated) failure artifacts — gitignored
```

---

## Setup

```bash
cd tests
npm install          # installs @playwright/test (+ browsers on first run)
npx playwright install   # download browser binaries (chromium/firefox/webkit)
```

## Running

```bash
npm test                     # all tests (headless, 3 browsers)
npm run test:headed          # with visible browser windows
npm run test:ui              # interactive UI mode
npm run test:smoke           # only @smoke-tagged tests (fast sanity pass)
npm run test:pages           # only @pages tests
npm run test:auth            # only @auth tests
npm run test:buttons         # only @buttons tests
npm run test:infra           # only @infra tests
npm run report               # open the HTML report of the last run
```

Target a different environment (defaults to production):
```bash
BASE_URL=http://localhost npm test
```

## Test tags

Specs are tagged so suites can be selected with `--grep`:
`@smoke` (5) · `@buttons` (6) · `@pages` (2) · `@auth` (1) · `@infra` (2) · `@api` (1)

## `api-smoke.js` — the non-Playwright smoke test

A plain Node script that sends **one enrollment POST** to `http://localhost:3000/api/enroll` and prints the response. Run it with the backend up:

```bash
node tests/api-smoke.js                      # backend exposed on localhost:3000
# or on the server, inside the container:
docker exec devopsacademy-backend node /app/test-api.js   # (if present in image)
```

⚠️ It writes real test data into the production MongoDB — don't run it repeatedly against production.

---

## CI notes

- `playwright.config.ts` reads `process.env.CI`: retries twice, single worker, and `forbidOnly` in CI — but no CI workflow runs these tests yet (they're run locally).
- `trace: 'on-first-retry'`, `screenshot`/`video` on failure → artifacts land in `test-results/` (gitignored).
